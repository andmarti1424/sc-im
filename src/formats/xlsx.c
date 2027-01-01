/*******************************************************************************
 * Copyright (c) 2013-2025, Andrés G. Martinelli <andmarti@gmail.com>          *
 * All rights reserved.                                                        *
 *                                                                             *
 * This file is a part of sc-im                                                *
 *                                                                             *
 * sc-im is a spreadsheet program that is based on sc. The original authors    *
 * of sc are James Gosling and Mark Weiser, and mods were later added by       *
 * Chuck Martin.                                                               *
 *                                                                             *
 * Redistribution and use in source and binary forms, with or without          *
 * modification, are permitted provided that the following conditions are met: *
 * 1. Redistributions of source code must retain the above copyright           *
 *    notice, this list of conditions and the following disclaimer.            *
 * 2. Redistributions in binary form must reproduce the above copyright        *
 *    notice, this list of conditions and the following disclaimer in the      *
 *    documentation and/or other materials provided with the distribution.     *
 * 3. All advertising materials mentioning features or use of this software    *
 *    must display the following acknowledgement:                              *
 *    This product includes software developed by Andrés G. Martinelli         *
 *    <andmarti@gmail.com>.                                                    *
 * 4. Neither the name of the Andrés G. Martinelli nor the                     *
 *   names of other contributors may be used to endorse or promote products    *
 *   derived from this software without specific prior written permission.     *
 *                                                                             *
 * THIS SOFTWARE IS PROVIDED BY ANDRÉS G. MARTINELLI ''AS IS'' AND ANY         *
 * EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED   *
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE      *
 * DISCLAIMED. IN NO EVENT SHALL ANDRÉS G. MARTINELLI BE LIABLE FOR ANY        *
 * DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES  *
 * (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;*
 * LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND *
 * ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT  *
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE       *
 * THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.           *
 *******************************************************************************/

/**
 * \file xlsx.c
 * \author Andrés G. Martinelli <andmarti@gmail.com>
 * \date 2017-07-18
 * \brief TODO Write a tbrief file description.
 *
 * \details xlsx import requires:
 * - libzip-dev
 * - libxml2-dev
 *
 * \details xlsx export requires
 * - libxlsxwriter
 */

#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <limits.h>  // for INT_MAX
#include <ctype.h>   // for isdigit
#include <stdlib.h>  // for atoi
#include <math.h>    // for floor, rint

#include "../macros.h"
#include "../sc.h"
#include "../sheet.h"
#include "../cmds/cmds.h"
#include "../tui.h"
#include "../conf.h"
#include "../lex.h"
#include "../interp.h"
#include "../utils/string.h"
#include "../utils/serial_date.h"
#include "../file.h"
#include "../xmalloc.h" // for scxfree

extern struct session * session;

#ifdef XLSX
#include <zip.h>
#include <libxml/parser.h>
#include <libxml/tree.h>
#include "xlsx.h"

extern int yyparse(void);

/**
 * \brief Get the first child of a node, or its next one, with a name
 * \param[in] node node where the search starts. It is included
 * \param[in] name
 * \return node, or NULL if there is not any
 */
static xmlNode * find_node(xmlNode * node, const char * name) {
    for (; node != NULL; node = node->next)
        if (node->type == XML_ELEMENT_NODE && ! strcmp((char *) node->name, name)) return node;
    return NULL;
}


/**
 * \brief Convert the line breaks of a text to the ones of sc-im: a backslash and a n
 * \param[in] text it is freed
 * \return new text. It must be freed with xmlFree()
 */
static char * convert_line_breaks(char * text) {
    char * s, * out = xmlMalloc(strlen(text) * 2 + 1), * o = out;
    for (s = text; *s != '\0'; s++) {
        if (*s != '\n' && *s != '\r') {
            *o++ = *s;
            continue;
        }
        if (*s == '\r' && s[1] == '\n') s++;
        *o++ = '\\';
        *o++ = 'n';
    }
    *o = '\0';
    xmlFree(text);
    return out;
}


/**
 * \brief Get the text of a cell, or of a shared string
 * \details If it has several formats, it is split in parts, and each one has its text: <r><t>ne</t></r><r><t>gro</t></r>
 * \param[in] node si or is
 * \return the text, that has to be freed with xmlFree
 */
static char * get_xlsx_text(xmlNode * node) {
    xmlChar * text = xmlStrdup((const xmlChar *) "");
    xmlNode * child, * t;
    for (child = node == NULL ? NULL : node->children; child != NULL; child = child->next) {
        t = NULL;
        if (child->type != XML_ELEMENT_NODE) continue;
        if (! strcmp((char *) child->name, "t")) t = child;
        else if (! strcmp((char *) child->name, "r")) t = find_node(child->children, "t");
        if (t == NULL) continue;
        xmlChar * part = xmlNodeGetContent(t);
        text = xmlStrcat(text, part);
        xmlFree(part);
    }
    return convert_line_breaks((char *) text);
}


/**
 * \brief Get the id of the number format of a style
 * \param[in] doc_styles DOM of the styles file
 * \param[in] pos number of style. 0 is the first "xf"
 * \return the id. -1 if there is not any
 */
static int get_xlsx_format_id(xmlDocPtr doc_styles, int pos) {
    if (doc_styles == NULL || xmlDocGetRootElement(doc_styles) == NULL) return -1;
    xmlNode * node = find_node(xmlDocGetRootElement(doc_styles)->children, "cellXfs");
    if (node != NULL) node = find_node(node->children, "xf");
    while (node != NULL && pos-- > 0) node = find_node(node->next, "xf");
    if (node == NULL) return -1;

    char * id = (char *) xmlGetProp(node, (xmlChar *) "numFmtId");
    int n = id == NULL ? -1 : atoi(id);
    xmlFree(id);
    return n;
}


/**
 * \brief Get the code of a number format that is not one of the predefined ones
 * \param[in] doc_styles DOM of the styles file
 * \param[in] id
 * \return the code, that has to be freed with xmlFree. NULL if there is not any
 */
static char * get_xlsx_format_code(xmlDocPtr doc_styles, int id) {
    xmlNode * node = find_node(xmlDocGetRootElement(doc_styles)->children, "numFmts");
    if (node != NULL) node = find_node(node->children, "numFmt");
    for (; node != NULL; node = find_node(node->next, "numFmt")) {
        char * node_id = (char *) xmlGetProp(node, (xmlChar *) "numFmtId");
        int found = node_id != NULL && atoi(node_id) == id;
        xmlFree(node_id);
        if (found) return (char *) xmlGetProp(node, (xmlChar *) "formatCode");
    }
    return NULL;
}


#define HAS_DATE 1
#define HAS_TIME 2

/**
 * \brief Convert the code of a number format to a format of strftime, if it is a date or a time
 * \details Ex: yyyy-mm-dd h:mm is "%Y-%m-%d %-H:%M"
 * \param[in] code
 * \param[out] out
 * \param[in] size of out
 * \return HAS_DATE, HAS_TIME, both of them, or 0 if it is the format of a number
 */
static int xlsx_code_to_strftime(const char * code, char * out, size_t size) {
    const char * p = code, * q;
    int type = 0, after_hour = 0;
    size_t len = 0;
    int ampm = strcasestr(code, "AM/PM") != NULL || strcasestr(code, "A/P") != NULL;
    out[0] = '\0';

    // just the first section is used: the others are for negative numbers, zeros and texts
    while (*p != '\0' && *p != ';' && len + 8 < size) {
        const char * add = NULL;
        int n = 1;
        char ch = tolower((unsigned char) *p);

        if (*p == '"') {                                       // text between quotes
            for (p++; *p != '\0' && *p != '"' && len + 8 < size; p++) {
                if (*p == '%') out[len++] = '%';
                out[len++] = *p;
            }
            if (*p == '"') p++;
            continue;
        } else if (*p == '\\' && p[1] != '\0') {               // the next character is a text
            if (p[1] == '%') out[len++] = '%';
            out[len++] = p[1];
            p += 2;
            continue;
        } else if ((*p == '_' || *p == '*') && p[1] != '\0') { // space, or fill
            p += 2;
            continue;
        } else if (*p == '[') {                                // color, language, or a time that can be more than a day
            if (p[1] != '\0' && strchr("hms", tolower((unsigned char) p[1])) != NULL && (p[2] == ']' || p[2] == p[1])) return 0;
            while (*p != '\0' && *p != ']') p++;
            if (*p == ']') p++;
            continue;
        } else if (! strncasecmp(p, "AM/PM", 5)) {
            add = "%p";
            n = 5;
        } else if (! strncasecmp(p, "A/P", 3)) {
            add = "%p";
            n = 3;
        } else if (strchr("ymdhs", ch) != NULL) {
            while (tolower((unsigned char) p[n]) == ch) n++;
            if (ch == 'm') { // month, or minutes if it is after the hour, or before the seconds
                for (q = p + n; *q != '\0' && strchr(":. ", *q) != NULL; q++);
                if (n < 3 && (after_hour || tolower((unsigned char) *q) == 's')) ch = 'i';
            }
            add = ch == 'y' ? (n > 2 ? "%Y" : "%y") :
                  ch == 'm' ? (n > 3 ? "%B" : n == 3 ? "%b" : n == 2 ? "%m" : "%-m") :
                  ch == 'd' ? (n > 3 ? "%A" : n == 3 ? "%a" : n == 2 ? "%d" : "%-d") :
                  ch == 'h' ? (n > 1 ? (ampm ? "%I" : "%H") : (ampm ? "%-I" : "%-H")) :
                  ch == 'i' ? "%M" : "%S";
            type |= strchr("ymd", ch) != NULL ? HAS_DATE : HAS_TIME;
            after_hour = ch == 'h';
            if (ch == 's' && p[n] == '.' && p[n+1] == '0') for (n++; p[n] == '0'; n++); // parts of a second are not shown
        } else {
            if (*p == '%') out[len++] = '%';
            out[len++] = *p;
        }
        if (add != NULL) {
            strcpy(out + len, add);
            len += strlen(add);
        }
        p += n;
    }
    out[len] = '\0';
    return type;
}


/**
 * \brief Get the format of a date or time
 * \param[in] doc_styles DOM of the styles file
 * \param[in] style number of style of the cell
 * \param[out] out format of strftime
 * \param[in] size of out
 * \return see xlsx_code_to_strftime()
 */
static int get_xlsx_date_format(xmlDocPtr doc_styles, int style, char * out, size_t size) {
    int id = get_xlsx_format_id(doc_styles, style), type = 0;
    char * code;
    // the predefined ones are not in the file. 14 and 22 depend on the regional settings
    static const char * codes[] = { "dd/mm/yyyy", "d-mmm-yy", "d-mmm", "mmm-yy", "h:mm AM/PM", "h:mm:ss AM/PM", "h:mm", "h:mm:ss",
                                    "dd/mm/yyyy h:mm" };
    if (id >= 14 && id <= 22) {
        type = xlsx_code_to_strftime(codes[id-14], out, size);
    } else if (id == 45 || id == 47) {
        type = xlsx_code_to_strftime("mm:ss", out, size);
    } else if (id > 0 && (code = get_xlsx_format_code(doc_styles, id)) != NULL) {
        type = xlsx_code_to_strftime(code, out, size);
        xmlFree(code);
    }
    return type;
}


// formulas are imported when all the sheets were read, as they can use cells of any of them
struct xlsx_formula {
    struct sheet * sh;
    int row, col;
    char * formula;
};
static struct xlsx_formula * formulas = NULL;
static int n_formulas = 0, size_formulas = 0;


/**
 * \brief Keep the formula of a cell, to import it later
 * \param[in] r
 * \param[in] c
 * \param[in] formula
 * \return none
 */
static void add_xlsx_formula(int r, int c, const char * formula) {
    if (n_formulas == size_formulas) {
        size_formulas = size_formulas ? size_formulas * 2 : 256;
        formulas = (struct xlsx_formula *) scxrealloc((char *) formulas, size_formulas * sizeof(struct xlsx_formula));
    }
    formulas[n_formulas++] = (struct xlsx_formula) { session->cur_doc->cur_sh, r, c, strdup(formula) };
}


// characters of the names of sheets, functions and cells. the ones that are not ascii can be letters
#define IS_NAME(c) (isalnum((unsigned char) (c)) || (c) == '_' || (c) == '.' || ((c) & 0x80))


/**
 * \brief Get the number of a column
 * \param[in] pos position of a cell, as AB12. It can be after the last column of sc-im
 * \return number of column. 0 is the first one
 */
static int get_xlsx_col(const char * pos) {
    int c = 0;
    while (isalpha((unsigned char) *pos) && c < 1000000) c = c * 26 + toupper((unsigned char) *pos++) - 'A' + 1;
    return c > 0 ? c - 1 : 0;
}


/**
 * \brief Check if a text is one of the errors of Excel
 * \param[in] s
 * \param[out] len its length
 * \return the function of sc-im that gives that error. NULL if it is not an error
 */
static const char * get_xlsx_error(const char * s, size_t * len) {
    static const char * errors[] = { "#REF!", "#VALUE!", "#DIV/0!", "#N/A", "#NAME?", "#NUM!", "#NULL!", "#SPILL!", "#CALC!" };
    for (size_t i = 0; i < sizeof(errors) / sizeof(errors[0]); i++) {
        *len = strlen(errors[i]);
        if (! strncmp(s, errors[i], *len)) return i == 0 ? "@ref" : "@err";
    }
    return NULL;
}


/**
 * \brief Convert the names of the sheets of a formula: from 'My sheet'!A1 to {"My sheet"}!A1
 * \details The rest of it is converted to uppercase, except texts.
 * Previous versions of sc-im exported {"My sheet"}!A0 to xlsx, with the row of sc-im
 * if it was other sheet. Those ones are read too.
 * \param[in] formula
 * \param[in] sheet name of the sheet of the cell
 * \param[in] functions names of functions in xlsx and in sc-im
 * \param[in] n number of functions
 * \return formula in the format of sc-im. It must be freed by the caller
 */
static char * convert_xlsx_formula(const char * formula, const char * sheet, const char * functions[][2], int n) {
    const char * s = formula, * end;
    size_t len = strlen(formula);
    // the worst case is a function: a @ is added to it. a name of a sheet gets 4 characters more: a! -> {"a"}!
    char * out = scxmalloc(len * 6 + 1), * o = out;
    const char * error;
    int i;

    while (*s != '\0') {
        // text. a double quote in it is written twice
        if (*s == '"') {
            *o++ = *s++;
            while (*s != '\0') {
                if (*s == '"' && s[1] != '"') break;
                if (*s == '"') *o++ = '\\', s++;
                *o++ = *s++;
            }
            if (*s == '"') *o++ = *s++;

        // #REF!
        } else if ((error = get_xlsx_error(s, &len)) != NULL) {
            o += sprintf(o, "%s", error);
            s += len;

        // 'My sheet'!
        } else if (*s == '\'') {
            *o++ = '{';
            *o++ = '"';
            for (s++; *s != '\0' && (*s != '\'' || s[1] == '\''); s++) {
                if (*s == '\'') s++;
                if (*s == '"') *o++ = '\\';
                *o++ = *s;
            }
            if (*s == '\'') s++;
            *o++ = '"';
            *o++ = '}';

        // {"My sheet"}!A0
        } else if (! strncmp(s, "{\"", 2) && (end = strstr(s, "\"}!")) != NULL) {
            int same = strlen(sheet) == (size_t) (end - s - 2) && ! strncmp(s + 2, sheet, end - s - 2);
            end += 3;
            while (s < end) *o++ = *s++;
            if (same) continue;
            while (*s == '$' || isalpha((unsigned char) *s)) *o++ = *s++;
            if (isdigit((unsigned char) *s)) {
                o += sprintf(o, "%d", atoi(s) + 1);
                while (isdigit((unsigned char) *s)) s++;
            }

        // ONE! or a function, a cell, a number...
        } else if (IS_NAME(*s)) {
            for (end = s; IS_NAME(*end); end++);
            if (*end == '!' && end[1] != '=' && (s == formula || s[-1] != '#')) {
                *o++ = '{';
                *o++ = '"';
                while (s < end) *o++ = *s++;
                *o++ = '"';
                *o++ = '}';
            } else {
                char * word = strndup(s, end - s);
                uppercase(word);
                for (i = 0; i < n; i++) {
                    char * aux = str_replace(word, functions[i][0], functions[i][1]);
                    free(word);
                    word = aux;
                }
                strcpy(o, word);
                o += strlen(o);
                free(word);
                s = end;
            }
        } else {
            *o++ = *s++;
        }
    }
    *o = '\0';
    return out;
}


/**
 * \brief Import the formula of a cell of the current sheet
 * \param[in] r
 * \param[in] c
 * \param[in] formula
 * \return none
 */
static void import_xlsx_formula(int r, int c, const char * formula) {
    // we take some excel common function and adds a @ to them
    // we replace count sum avg with @count, @sum, @prod, @avg, @min, @max
    static const char * functions[][2] = {
        { "COUNT", "@COUNT" }, { "@COUNTA", "@COUNT" }, { "SUM", "@SUM" }, { "PRODUCT", "@PROD" }, { "AVERAGE", "@AVG" },
        { "MIN", "@MIN" }, { "MAX", "@MAX" }, { "ABS", "@ABS" }, { "STDEV", "@STDDEV" }
    };
    char * strf = convert_xlsx_formula(formula, session->cur_doc->cur_sh->name, functions, sizeof(functions) / sizeof(functions[0]));
    // we send the formula to the interpreter and hope to resolve it!
    const char * name;
    import_number(r, c, find_missing_sheet(session->cur_doc, strf, &name) ? "@ref" : strf);
    scxfree(strf);
}


/**
 * \brief Import the cells of a sheet
 * \details This function takes the sheetfile DOM and builds the tbl
 * spreadsheet (sc-im format)
 * \param[in] doc
 * \param[in] doc_strings NULL if the file has not any
 * \param[in] doc_styles
 * \return none
 */

void get_sheet_data(xmlDocPtr doc, xmlDocPtr doc_strings, xmlDocPtr doc_styles) {
    struct sheet * sh = session->cur_doc->cur_sh;
    xmlNode * node, * row, * cell;
    xmlNode ** strings = NULL; // shared strings, by its number
    int n_strings = 0, size = 0;
    int r = 0, c;

    if (xmlDocGetRootElement(doc) == NULL) return;
    if (doc_strings != NULL && xmlDocGetRootElement(doc_strings) != NULL)
        for (node = find_node(xmlDocGetRootElement(doc_strings)->children, "si"); node != NULL; node = find_node(node->next, "si")) {
            if (n_strings == size) {
                size = size ? size * 2 : 256;
                strings = (xmlNode **) scxrealloc((char *) strings, size * sizeof(xmlNode *));
            }
            strings[n_strings++] = node;
        }

    // we go forward up to sheet data
    node = find_node(xmlDocGetRootElement(doc)->children, "sheetData");
    for (row = node == NULL ? NULL : find_node(node->children, "row"); row != NULL; row = find_node(row->next, "row")) {
        // the position of the rows and the cells is optional. without it, they are after the previous one
        char * pos = (char *) xmlGetProp(row, (xmlChar *) "r");
        r = pos != NULL ? atoi(pos) : r + 1;
        xmlFree(pos);

        c = -1;
        for (cell = find_node(row->children, "c"); cell != NULL; cell = find_node(cell->next, "c")) {
            pos = (char *) xmlGetProp(cell, (xmlChar *) "r");
            c = pos != NULL ? get_xlsx_col(pos) : c + 1;
            xmlFree(pos);

            // the first row is removed after the load, so there is one less. the cell can have just a format
            if (cell->children == NULL ? c >= ABSMAXCOLS || r >= MAXROWS : ! fits_in_sheet(r, c + 1, MAXROWS - 1)) continue;

            char * type = (char *) xmlGetProp(cell, (xmlChar *) "t");
            char * style = (char *) xmlGetProp(cell, (xmlChar *) "s");
            xmlNode * f = find_node(cell->children, "f");
            xmlNode * v = find_node(cell->children, "v");
            char * formula = f == NULL ? NULL : (char *) xmlNodeGetContent(f);
            char * value = v == NULL ? NULL : (char *) xmlNodeGetContent(v);
            char * text = NULL;
            char date_format[BUFFERSIZE];
            int is_date;
            const char * error;
            size_t len;
            if (type == NULL) type = (char *) xmlStrdup((const xmlChar *) "n");

            // what is empty is the same as what does not exist
            if (formula != NULL && formula[0] == '\0') {
                xmlFree(formula);
                formula = NULL;
            }
            if (value != NULL && value[0] == '\0') {
                xmlFree(value);
                value = NULL;
            }
            // dont handle shared formulas right now
            if (formula != NULL && xmlHasProp(f, (xmlChar *) "t")) {
                char * shared = (char *) xmlGetProp(f, (xmlChar *) "t");
                if (! strcmp(shared, "shared")) {
                    xmlFree(formula);
                    formula = NULL;
                }
                xmlFree(shared);
            }

            if (! strcmp(type, "s")) {                // shared string
                int n = value == NULL ? -1 : atoi(value);
                if (n >= 0 && n < n_strings) text = get_xlsx_text(strings[n]);

            } else if (! strcmp(type, "inlineStr")) { // text in the cell
                text = get_xlsx_text(find_node(cell->children, "is"));

            } else if (! strcmp(type, "str") && formula != NULL && value != NULL &&
                       (error = get_xlsx_error(value, &len)) != NULL && value[len] == '\0') { // error written by sc-im
                if (get_conf_int("xlsx_readformulas")) add_xlsx_formula(r, c, formula);
                else import_number(r, c, error);

            } else if (! strcmp(type, "str")) {       // text that is the result of a formula
                if (value != NULL) text = convert_line_breaks((char *) xmlStrdup((xmlChar *) value));
                else if (formula != NULL) add_xlsx_formula(r, c, formula);

            // handle the formula if that is what's desidered!!
            // some programs do not save the result: there is just the formula to read
            } else if (formula != NULL && (value == NULL || get_conf_int("xlsx_readformulas"))) {
                add_xlsx_formula(r, c, formula);

            } else if (value != NULL && ! strcmp(type, "e")) {
                import_number(r, c, ! strcmp(value, "#REF!") ? "@ref" : "@err");

            } else if (value != NULL && style != NULL &&
                       (is_date = get_xlsx_date_format(doc_styles, atoi(style), date_format, sizeof(date_format)))) {
                char number[64];
                double serial = atof(value);
                // a time without a day is less than 1
                if (is_date & HAS_DATE || serial >= 1) serial -= SERIAL_EPOCH;
                // to ms, or 04:04:04 could end as 04:04:03
                snprintf(number, sizeof(number), "%.3f", local_to_epoch(rint(serial * 86400 * 1000) / 1000));
                import_number(r, c, number);
                struct ent * n = lookat(sh, r, c);
                if (n->format != NULL) scxfree(n->format);
                n->format = scxmalloc(strlen(date_format) + 2);
                sprintf(n->format, "d%s", date_format);

            // numbers, and results of formulas
            } else if (value != NULL) {
                if (isnumeric(value)) import_number(r, c, value);
                else {
                    char number[64];
                    snprintf(number, sizeof(number), "%.17g", atof(value));
                    import_number(r, c, number);
                }
            }
            if (text != NULL && text[0] != '\0') import_text(r, c, text);

            xmlFree(text);
            xmlFree(value);
            xmlFree(formula);
            xmlFree(style);
            xmlFree(type);
        }
    }
    if (strings != NULL) scxfree((char *) strings);
    return;
}


/**
 * \brief Import all the sheets of a xlsx file
 *
 * \param[in] fname
 * \param[in] encoding not used
 *
 * \return 0 on success. -1 on error
 */

/**
 * \brief Read and parse a xml file of the zip
 *
 * \param[in] za
 * \param[in] name
 * \param[in] required show an error if the file cannot be read
 *
 * \return DOM of the file, that has to be freed. NULL if it cannot be read
 */

static xmlDoc * read_xlsx_xml(struct zip * za, const char * name, int required) {
    struct zip_stat sb;
    struct zip_file * zf = zip_fopen(za, name, ZIP_FL_UNCHANGED);
    if (zf == NULL || zip_stat(za, name, ZIP_FL_UNCHANGED, &sb) != 0) {
        if (required) sc_error("cannot open %s file.", name);
        if (zf != NULL) zip_fclose(zf);
        return NULL;
    }

    xmlDoc * doc = NULL;
    char * content = sb.size > INT_MAX ? NULL : (char *) malloc(sb.size + 1);
    zip_int64_t len = content == NULL ? -1 : zip_fread(zf, content, sb.size);
    zip_fclose(zf);
    if (len < 0) {
        sc_error("cannot read file %s.", name);
    } else {
        if (len > 0) doc = xmlReadMemory(content, len, name, NULL, XML_PARSE_NOBLANKS | XML_PARSE_NOERROR | XML_PARSE_NOWARNING);
        if (doc != NULL && xmlDocGetRootElement(doc) == NULL) {
            xmlFreeDoc(doc);
            doc = NULL;
        }
        if (doc == NULL && required) sc_error("cannot parse %s file.", name);
    }
    free(content);
    return doc;
}


/**
 * \brief Get the name of the file that has the content of a sheet
 *
 * \details It is in the relations of the workbook. sheetId is not the number
 * of the file: they differ if sheets were deleted or moved. It is only used
 * if the sheet has no relation.
 *
 * \param[in] doc_rels DOM of the relations of the workbook. it could be NULL
 * \param[in] sheet node of the sheet in the workbook
 * \param[out] out
 * \param[in] size size of out
 *
 * \return 0 if it is not a sheet with cells, as the ones that are only a chart. 1 otherwise
 */

static int get_xlsx_sheet_filename(xmlDocPtr doc_rels, xmlNode * sheet, char * out, size_t size) {
    int is_worksheet = 1;
    char * sheet_id = (char *) xmlGetProp(sheet, (xmlChar *) "sheetId");
    char * rel_id = (char *) xmlGetProp(sheet, (xmlChar *) "id"); // r:id
    xmlNode * rel = doc_rels == NULL || rel_id == NULL ? NULL : find_node(xmlDocGetRootElement(doc_rels)->children, "Relationship");

    out[0] = '\0';
    for (; rel != NULL; rel = find_node(rel->next, "Relationship")) {
        char * id = (char *) xmlGetProp(rel, (xmlChar *) "Id");
        int found = id != NULL && ! strcmp(id, rel_id);
        xmlFree(id);
        if (! found) continue;

        char * type = (char *) xmlGetProp(rel, (xmlChar *) "Type");
        char * target = (char *) xmlGetProp(rel, (xmlChar *) "Target");
        char * last = type == NULL ? NULL : strrchr(type, '/');
        if (last != NULL && strcmp(last, "/worksheet")) is_worksheet = 0;
        // the target is relative to the directory of the workbook, or absolute
        if (target != NULL && target[0] == '/') snprintf(out, size, "%s", target + 1);
        else if (target != NULL) snprintf(out, size, "xl/%s", target);
        xmlFree(type);
        xmlFree(target);
        break;
    }

    if (out[0] == '\0') snprintf(out, size, "xl/worksheets/sheet%s.xml", sheet_id == NULL ? "" : sheet_id);
    xmlFree(sheet_id);
    xmlFree(rel_id);
    return is_worksheet;
}



int open_xlsx(char * fname, char * encoding) {
    struct zip * za;
    int err;
    int res = 0;
    int sheets = 0, n_loaded = 0, i;
    struct sheet ** loaded = NULL;

    // open zip file
    if ((za = zip_open(fname, 0, &err)) == NULL) {
        zip_error_t error;
        zip_error_init_with_code(&error, err);
        sc_error("can't open zip archive `%s': %s", fname, zip_error_strerror(&error));
        zip_error_fini(&error);
        return -1;
    }

    // this initialize the library and check potential ABI mismatches
    // between the version it was compiled for and the actual shared
    // library used.
    LIBXML_TEST_VERSION

    // xml file with sheet names
    xmlDoc * doc_workbook = read_xlsx_xml(za, "xl/workbook.xml", 1);
    if (doc_workbook == NULL) {
        xmlCleanupParser();
        zip_discard(za);
        return -1;
    }

    // some files may not have these ones
    xmlDoc * doc_rels = read_xlsx_xml(za, "xl/_rels/workbook.xml.rels", 0);
    xmlDoc * doc_strings = read_xlsx_xml(za, "xl/sharedStrings.xml", 0);
    xmlDoc * doc_styles = read_xlsx_xml(za, "xl/styles.xml", 0);

    // here traverse for the sheets
    xmlNode * node = find_node(xmlDocGetRootElement(doc_workbook)->children, "sheets");
    if (node != NULL) node = find_node(node->children, "sheet");
    for (; node != NULL; node = find_node(node->next, "sheet")) {
        char sheet_filename [BUFFERSIZE];

        if (! get_xlsx_sheet_filename(doc_rels, node, sheet_filename, sizeof(sheet_filename))) continue;
        sheets++;

        xmlDoc * doc = read_xlsx_xml(za, sheet_filename, 1);
        if (doc == NULL) {
            res = -1;
            break;
        }

        char * sheet_name = (char *) xmlGetProp(node, (xmlChar *) "name");
        // it is not converted to wide characters: that depends on the locale
        linelim = 0;
        line_add_str("newsheet ");
        line_add_quoted(sheet_name == NULL ? "" : sheet_name);
        linelim = 0;
        yyparse();
        linelim = -1;
        xmlFree(sheet_name);

        get_sheet_data(doc, doc_strings, doc_styles);
        xmlFreeDoc(doc);

        loaded = (struct sheet **) scxrealloc((char *) loaded, (n_loaded + 1) * sizeof(struct sheet *));
        loaded[n_loaded++] = session->cur_doc->cur_sh;
    }

    // all the sheets have still the rows of Excel, that begin with 1
    for (i = 0; i < n_formulas; i++) {
        session->cur_doc->cur_sh = formulas[i].sh;
        import_xlsx_formula(formulas[i].row, formulas[i].col, formulas[i].formula);
        free(formulas[i].formula);
    }
    if (formulas != NULL) scxfree((char *) formulas);
    formulas = NULL;
    n_formulas = size_formulas = 0;

    for (i = 0; i < n_loaded; i++) {
        struct sheet * sh = session->cur_doc->cur_sh = loaded[i];
        auto_fit(sh, 0, sh->maxcols - 1, DEFWIDTH);
        deleterow(sh, sh->currow, 1);
    }
    if (loaded != NULL) scxfree((char *) loaded);

    if (sheets == 0) {
        sc_error("xl/workbook.xml has no sheets with cells.");
        res = -1;
    }

    xmlFreeDoc(doc_workbook);
    xmlFreeDoc(doc_rels);
    xmlFreeDoc(doc_strings);
    xmlFreeDoc(doc_styles);

    // Free the global variables that may have been allocated by the parser
    xmlCleanupParser();

    // the file was only read
    zip_discard(za);
    return res;
}
#endif

#ifdef XLSX_EXPORT
#include "xlsxwriter.h"
/**
 * \brief export_xlsx()
 * \param[in] filename
 * \return 0 on success
 */
int export_xlsx(char * filename) {
    int row, col;
    struct ent ** pp;
    struct roman * roman = session->cur_doc;
    lxw_workbook  * workbook  = workbook_new(filename);
    if (workbook == NULL) return -1;

    int ignore_hidden = get_conf_int("ignore_hidden");
    struct sheet * sh = roman->first_sh;
    while (sh != NULL) {
        // the file is not touched until the workbook is closed
        if (workbook_validate_sheet_name(workbook, sh->name) != LXW_NO_ERROR) {
            sc_error("The name of the sheet \"%s\" is not valid in xlsx files", sh->name);
            lxw_workbook_free(workbook);
            return -1;
        }

        lxw_worksheet * worksheet = workbook_add_worksheet(workbook, sh->name);

        for (row = 0; row <= sh->maxrow; row++)
            for (pp = ATBL(sh, sh->tbl, row, col = 0); col <= sh->maxcol; col++, pp++) {
                // ignore hidden rows
                if (ignore_hidden && sh->row_hidden[row]) continue;

                if (*pp) {
                    // Check format here
                    lxw_format * format = workbook_add_format(workbook);

                    // handle alignment
                    if ((*pp)->label && (*pp)->flags & is_label)          // center align
                        format_set_align(format, LXW_ALIGN_CENTER);
                    else if ((*pp)->label && (*pp)->flags & is_leftflush) // left align
                        format_set_align(format, LXW_ALIGN_LEFT);
                    else if ((*pp)->label)                                // right align
                        format_set_align(format, LXW_ALIGN_RIGHT);

                    // handle bold, italic and underline
                    if ((*pp)->ucolor != NULL && (*pp)->ucolor->bold)
                        format_set_bold(format);
                    else if ((*pp)->ucolor != NULL && (*pp)->ucolor->italic)
                        format_set_italic(format);
                    else if ((*pp)->ucolor != NULL && (*pp)->ucolor->underline)
                        format_set_underline(format, LXW_UNDERLINE_SINGLE);

                    // handle fg color
                    if ((*pp)->ucolor != NULL) {
                        int fgcolor = LXW_COLOR_UNSET; // custom colors and the default one are not exported
                        switch ((*pp)->ucolor->fg) {
                            case BLACK:
                                fgcolor = LXW_COLOR_BLACK;
                                break;
                            case RED:
                                fgcolor = LXW_COLOR_RED;
                                break;
                            case GREEN:
                                fgcolor = LXW_COLOR_GREEN;
                                break;
                            case YELLOW:
                                fgcolor = LXW_COLOR_YELLOW;
                                break;
                            case BLUE:
                                fgcolor = LXW_COLOR_BLUE;
                                break;
                            case MAGENTA:
                                fgcolor = LXW_COLOR_MAGENTA;
                                break;
                            case CYAN:
                                fgcolor = LXW_COLOR_CYAN;
                                break;
                            case WHITE:
                                fgcolor = LXW_COLOR_WHITE;
                                break;
                        }
                        if (fgcolor != LXW_COLOR_UNSET) format_set_font_color(format, fgcolor);
                    }

                    // handle bg color
                    if ((*pp)->ucolor != NULL) {
                        int bgcolor = LXW_COLOR_UNSET; // custom colors and the default one are not exported
                        switch ((*pp)->ucolor->bg) {
                            case BLACK:
                                bgcolor = LXW_COLOR_BLACK;
                                break;
                            case RED:
                                bgcolor = LXW_COLOR_RED;
                                break;
                            case GREEN:
                                bgcolor = LXW_COLOR_GREEN;
                                break;
                            case YELLOW:
                                bgcolor = LXW_COLOR_YELLOW;
                                break;
                            case BLUE:
                                bgcolor = LXW_COLOR_BLUE;
                                break;
                            case MAGENTA:
                                bgcolor = LXW_COLOR_MAGENTA;
                                break;
                            case CYAN:
                                bgcolor = LXW_COLOR_CYAN;
                                break;
                            case WHITE:
                                bgcolor = LXW_COLOR_WHITE;
                                break;
                        }
                        if (bgcolor != LXW_COLOR_UNSET) format_set_bg_color(format, bgcolor);
                    }

                    // an error. Excel calculates the formula, so it is an error there too. #VALUE! is the most general one
                    const char * error = (*pp)->cellerror == CELLOK ? NULL : (*pp)->cellerror == CELLREF ? "#REF!" : "#VALUE!";
                    if (error != NULL && ! ((*pp)->expr && get_conf_int("xlsx_readformulas"))) {
                        char formula[16];
                        sprintf(formula, "=%s", error);
                        worksheet_write_formula_str(worksheet, row, col, formula, format, error);

                        // dateformat
                    } else if (error == NULL && (*pp)->format && (*pp)->format[0] == 'd') {
                        char sc_format[BUFFERSIZE];
                        char * st = NULL;
                        strcpy(sc_format, &((*pp)->format[1]));

                        static const char * codes[][2] = {
                            {"%-d", "d"}, {"%-m", "m"}, {"%-H", "h"}, {"%-I", "h"}, {"%Y", "yyyy"}, {"%y", "yy"}, {"%m", "mm"}, {"%b", "mmm"}, {"%B", "mmmm"},
                            {"%d", "dd"}, {"%a", "ddd"}, {"%A", "dddd"}, {"%H", "hh"}, {"%I", "hh"},
                            {"%M", "mm"}, {"%S", "ss"}, {"%p", "AM/PM"}
                        };
                        size_t i;
                        for (i = 0; i < sizeof(codes) / sizeof(codes[0]); i++) {
                            st = str_replace(sc_format, codes[i][0], codes[i][1]);
                            strcpy(sc_format, st);
                            free(st);
                        }
                        format_set_num_format(format, sc_format);
                        worksheet_write_number(worksheet, row, col, ((*pp)->v + offset_at((time_t) floor((*pp)->v))) / 86400 + SERIAL_EPOCH, format);

                        // formula
                    } else if ((*pp) && (*pp)->expr && get_conf_int("xlsx_readformulas"))  {
                        editexp_excel(sh, (*pp)->row, (*pp)->col);

                        // names of functions that are different in xlsx. @count also counts the texts, like counta
                        static const char * names[][2] = {
                            {"@count", "counta"}, {"@sum", "sum"}, {"@prod", "product"}, {"@avg", "average"},
                            {"@min", "min"}, {"@max", "max"}, {"@abs", "abs"}, {"@stddev", "stdev"},
                            {"@ref", "#REF!"}, {"@err", "#VALUE!"}
                        };
                        char * strf, * formula = malloc(strlen(line) + 2);
                        sprintf(formula, "=%s", line);
                        size_t i;
                        for (i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
                            strf = str_replace(formula, names[i][0], names[i][1]);
                            free(formula);
                            formula = strf;
                        }
                        if (error != NULL) worksheet_write_formula_str(worksheet, row, col, formula, NULL, error);
                        else worksheet_write_formula_num(worksheet, row, col, formula, NULL, (*pp)->v);
                        free(formula);

                        // If a numeric value exists
                    } else if ( (*pp)->flags & is_valid) {
                        worksheet_write_number(worksheet, row, col, (*pp)->v, format);

                    } else if ((*pp)->label) {
                        if (count_text_lines((*pp)->label) > 1) {
                            // Excel needs "wrap text" to show the line breaks
                            char * text = str_replace((*pp)->label, "\\n", "\n");
                            format_set_text_wrap(format);
                            worksheet_write_string(worksheet, row, col, text, format);
                            free(text);
                        } else
                            worksheet_write_string(worksheet, row, col, (*pp)->label, format);
                    }
                    /* TODO: handle hidden rows and columns? */
                }
            }
        sh = sh->next;
    }

    // if the file can not be written, libxlsxwriter shows its own message. so it is checked before
    FILE * file = fopen(filename, "ab");
    if (file == NULL || fclose(file) != 0) {
        lxw_workbook_free(workbook);
        return -1;
    }
    return workbook_close(workbook);
}
#endif
