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
#include <ctype.h>   // for isdigit
#include <stdlib.h>  // for atoi
#include <math.h>    // for floor, rint

#include "../macros.h"
#include "../sc.h"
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
    clean_carrier((char *) text); // we handle padding
    return (char *) text;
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
 * \details Ex: yyyy-mm-dd hh:mm:ss is "%Y-%m-%d %H:%M:%S". Dates with "/" are always shown as "%d/%m/%Y"
 * \param[in] code
 * \param[out] out
 * \param[in] size of out
 * \return HAS_DATE, HAS_TIME, both of them, or 0 if it is the format of a number
 */
static int xlsx_code_to_strftime(const char * code, char * out, size_t size) {
    const char * p = code, * q;
    int type = 0, slash = 0, seconds = 0, after_hour = 0;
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
                  ch == 'm' ? (n > 3 ? "%B" : n == 3 ? "%b" : "%m") :
                  ch == 'd' ? (n > 3 ? "%A" : n == 3 ? "%a" : "%d") :
                  ch == 'h' ? (ampm ? "%I" : "%H") :
                  ch == 'i' ? "%M" : "%S";
            type |= strchr("ymd", ch) != NULL ? HAS_DATE : HAS_TIME;
            after_hour = ch == 'h';
            if (ch == 's') {
                seconds = 1;
                if (p[n] == '.' && p[n+1] == '0') for (n++; p[n] == '0'; n++); // parts of a second are not shown
            }
        } else {
            if (*p == '/') slash = 1;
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
    if (type & HAS_DATE && slash)
        snprintf(out, size, "%%d/%%m/%%Y%s", ! (type & HAS_TIME) ? "" : seconds ? " %H:%M:%S" : " %H:%M");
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
    if (id > 13 && id < 18) {
        snprintf(out, size, "%%d/%%m/%%Y");
        return HAS_DATE;
    } else if (id > 17 && id < 22) {
        snprintf(out, size, "%%H:%%M:%%S");
        return HAS_TIME;
    } else if (id == 22) {
        snprintf(out, size, "%%d/%%m/%%Y %%H:%%M");
        return HAS_DATE | HAS_TIME;
    } else if (id > 0 && (code = get_xlsx_format_code(doc_styles, id)) != NULL) {
        type = xlsx_code_to_strftime(code, out, size);
        xmlFree(code);
    }
    return type;
}


/**
 * \brief Import the formula of a cell
 * \param[in] r
 * \param[in] c
 * \param[in] formula
 * \return none
 */
static void import_xlsx_formula(int r, int c, const char * formula) {
    // we take some excel common function and adds a @ to them
    // we replace count sum avg with @count, @sum, @prod, @avg, @min, @max
    static const char * functions[][2] = {
        { "COUNT", "@COUNT" }, { "SUM", "@SUM" }, { "PRODUCT", "@PROD" }, { "AVERAGE", "@AVG" },
        { "MIN", "@MIN" }, { "MAX", "@MAX" }, { "ABS", "@ABS" }, { "STDEV", "@STDDEV" }
    };
    int i;
    // work on a copy: the text gets longer than the one in the xml
    char * strf = strdup(formula);
    uppercase(strf);
    for (i = 0; i < (int) (sizeof(functions) / sizeof(functions[0])); i++) {
        char * aux = str_replace(strf, functions[i][0], functions[i][1]);
        free(strf);
        strf = aux;
    }
    // we send the formula to the interpreter and hope to resolve it!
    import_number(r, c, strf);
    free(strf);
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
            c = pos != NULL ? atocol(pos, strcspn(pos, "0123456789")) : c + 1;
            xmlFree(pos);

            char * type = (char *) xmlGetProp(cell, (xmlChar *) "t");
            char * style = (char *) xmlGetProp(cell, (xmlChar *) "s");
            xmlNode * f = find_node(cell->children, "f");
            xmlNode * v = find_node(cell->children, "v");
            char * formula = f == NULL ? NULL : (char *) xmlNodeGetContent(f);
            char * value = v == NULL ? NULL : (char *) xmlNodeGetContent(v);
            char * text = NULL;
            char date_format[BUFFERSIZE];
            int is_date;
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

            } else if (! strcmp(type, "str")) {       // text that is the result of a formula
                if (value != NULL) text = (char *) xmlStrdup((xmlChar *) value);
                else if (formula != NULL) import_xlsx_formula(r, c, formula);

            // handle the formula if that is what's desidered!!
            // some programs do not save the result: there is just the formula to read
            } else if (formula != NULL && (value == NULL || get_conf_int("xlsx_readformulas"))) {
                import_xlsx_formula(r, c, formula);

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
 * \brief TODO Document open_xlsx()
 *
 * \param[in] fname
 * \param[in] encoding
 *
 * \return none
 */

int open_xlsx(char * fname, char * encoding) {
    //struct roman * roman = session->cur_doc;
    //struct sheet * sh = roman->cur_sh;
    struct zip * za;
    struct zip_file * zf;
    struct zip_stat sb_sheet, sb_strings, sb_styles, sh_strings;
    int err;
    int len;

    // open zip file
    if ((za = zip_open(fname, 0, &err)) == NULL) {
        zip_error_t error;
        zip_error_init_with_code(&error, err);
        sc_error("can't open zip archive `%s': %s", fname, zip_error_strerror(&error));
        zip_error_fini(&error);
        return -1;
    }


    // open xl/sharedStrings.xml
    char * name = "xl/sharedStrings.xml";
    zf = zip_fopen(za, name, ZIP_FL_UNCHANGED);
    char * strings = NULL;
    if (zf) {
        // some files may not have strings
        zip_stat(za, name, ZIP_FL_UNCHANGED, &sb_strings);
        strings = (char *) malloc(sb_strings.size);
        len = zip_fread(zf, strings, sb_strings.size);
        if (len < 0) {
            sc_error("cannot read file %s.\n", name);
            free(strings);
            return -1;
        }
        zip_fclose(zf);
    }

    // open xl/styles.xml
    name = "xl/styles.xml";
    zf = zip_fopen(za, name, ZIP_FL_UNCHANGED);
    if ( ! zf ) {
        sc_error("cannot open %s file.", name);
        if (strings != NULL) free(strings);
        return -1;
    }
    zip_stat(za, name, ZIP_FL_UNCHANGED, &sb_styles);
    char * styles = NULL;
    styles = (char *) malloc(sb_styles.size);
    len = zip_fread(zf, styles, sb_styles.size);
    if (len < 0) {
        sc_error("cannot read file %s.", name);
        if (strings != NULL) free(strings);
        free(styles);
        return -1;
    }
    zip_fclose(zf);

    //open xml file with sheet names
    name = "xl/workbook.xml";
    zf = zip_fopen(za, name, ZIP_FL_UNCHANGED);
    if ( zf ) {
        zip_stat(za, name, ZIP_FL_UNCHANGED, &sh_strings);
        char * wb_strings = (char *) malloc(sh_strings.size);
        len = zip_fread(zf, wb_strings, sh_strings.size);
        if (len < 0) {
            sc_error("cannot read file %s.", name);
            if (strings != NULL) free(strings);
            if (styles != NULL) free(styles);
            free(wb_strings);
            return -1;
        }
        zip_fclose(zf);

        // search workbook xml for sheet names
        xmlDoc * sheet_search = xmlReadMemory(wb_strings, sh_strings.size, "noname.xml", NULL, XML_PARSE_NOBLANKS);
        xmlNode * cur_node = xmlDocGetRootElement(sheet_search)->xmlChildrenNode;
        while (cur_node != NULL && strcmp((char *) cur_node->name,"sheets"))
            cur_node = cur_node->next;
        cur_node = cur_node->xmlChildrenNode;

        char * sheet_name = NULL;
        char * sheet_id = NULL;
        wchar_t cline [BUFFERSIZE];
        char sheet_filename [BUFFERSIZE];
        // here traverse for the sheets
        while (cur_node != NULL) {
            sheet_name = (char *) xmlGetProp(cur_node, (xmlChar *) "name");

            swprintf(cline, BUFFERSIZE, L"newsheet \"%s\"", sheet_name);
            send_to_interp(cline);

            sheet_id = (char *) xmlGetProp(cur_node, (xmlChar *) "sheetId");

            snprintf(sheet_filename, BUFFERSIZE, "xl/worksheets/sheet%s.xml", sheet_id);

            // open the sheet and load it
            //sheet_filename = name = "xl/worksheets/sheet1.xml";
            //open each xml sheet file and parse it
            zf = zip_fopen(za, sheet_filename, ZIP_FL_UNCHANGED);
            if ( ! zf ) {
                sc_error("cannot open %s file.", sheet_filename);
                if (strings != NULL) free(strings);
                if (styles != NULL) free(styles);
                return -1;
            }
            zip_stat(za, sheet_filename, ZIP_FL_UNCHANGED, &sb_sheet);
            char * sheet = NULL;
            sheet = (char *) malloc(sb_sheet.size);
            len = zip_fread(zf, sheet, sb_sheet.size);
            if (len < 0) {
                sc_error("cannot read file %s.", sheet_filename);
                if (strings != NULL) free(strings);
                if (styles != NULL) free(styles);
                if (sheet != NULL) free(sheet);
                return -1;
            }
            zip_fclose(zf);

            // XML parse for the sheet file
            xmlDoc * doc = NULL;
            xmlDoc * doc_strings = NULL;
            xmlDoc * doc_styles = NULL;

            // this initialize the library and check potential ABI mismatches
            // between the version it was compiled for and the actual shared
            // library used.
            LIBXML_TEST_VERSION

            // parse the file and get the DOM
            if (strings != NULL) // some files may not have strings
                doc_strings = xmlReadMemory(strings, sb_strings.size, "noname.xml", NULL, XML_PARSE_NOBLANKS);
            doc_styles = xmlReadMemory(styles, sb_styles.size, "noname.xml", NULL, XML_PARSE_NOBLANKS);
            doc = xmlReadMemory(sheet, sb_sheet.size, "noname.xml", NULL, XML_PARSE_NOBLANKS);

            if (doc == NULL) {
                sc_error("error: could not parse file");
                if (strings != NULL) free(strings);
                if (styles != NULL) free(styles);
                if (sheet != NULL) free(sheet);
                return -1;
            }

            get_sheet_data(doc, doc_strings, doc_styles);

            // free the document
            xmlFreeDoc(doc);
            xmlFreeDoc(doc_strings);
            xmlFreeDoc(doc_styles);

            // now free and iterate to other sheet
            xmlFree(sheet_name);
            sheet_name = NULL;
            xmlFree(sheet_id);
            sheet_id = NULL;
            if (sheet != NULL) free(sheet);

            struct roman * roman = session->cur_doc;
            struct sheet * sh = roman->cur_sh;
            auto_fit(sh, 0, sh->maxcols, DEFWIDTH);
            deleterow(sh, sh->currow, 1);

            cur_node = cur_node->next;
        }
        xmlFreeDoc(sheet_search);
        if (wb_strings != NULL) free(wb_strings);
    }

    // Free the global variables that may have been allocated by the parser
    xmlCleanupParser();

    // free both styles and strings variables
    if (strings != NULL) free(strings);
    if (styles != NULL) free(styles);

    // close zip file
    if (zip_close(za) == -1) {
        sc_error("cannot close zip archive `%s'", fname);
        return -1;
    }

    return 0;
}
#endif

#ifdef XLSX_EXPORT
#include "xlsxwriter.h"
/**
 * \brief export_xlsx()
 * \param[in] filename
 * \return none
 */
int export_xlsx(char * filename) {
    int row, col;
    struct ent ** pp;
    struct roman * roman = session->cur_doc;
    lxw_workbook  * workbook  = workbook_new(filename);

    int ignore_hidden = get_conf_int("ignore_hidden");
    struct sheet * sh = roman->first_sh;
    while (sh != NULL) {

        lxw_worksheet * worksheet = workbook_add_worksheet(workbook, sh->name);
        int bkp_currow = sh->currow;
        sh->currow = 0;
        insert_row(sh, 0); //add a row so that scim formulas apply to excel

        for (row = 0; row <= sh->maxrow+1; row++)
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
                    if ((*pp)->ucolor != NULL && (*pp)->ucolor->fg) {
                        int fgcolor;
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
                        format_set_font_color(format, fgcolor);
                    }

                    // handle bg color
                    if ((*pp)->ucolor != NULL && (*pp)->ucolor->bg) {
                        int bgcolor;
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
                        format_set_bg_color(format, bgcolor);
                    }

                    // dateformat
                    if ((*pp) && (*pp)->format && (*pp)->format[0] == 'd') {
                        char sc_format[BUFFERSIZE];
                        char * st = NULL;
                        strcpy(sc_format, &((*pp)->format[1]));

                        static const char * codes[][2] = {
                            {"%Y", "yyyy"}, {"%y", "yy"}, {"%m", "mm"}, {"%b", "mmm"}, {"%B", "mmmm"},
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
                        worksheet_write_number(worksheet, row-1, col, ((*pp)->v + offset_at((time_t) floor((*pp)->v))) / 86400 + SERIAL_EPOCH, format);

                        // formula
                    } else if ((*pp) && (*pp)->expr && get_conf_int("xlsx_readformulas"))  {
                        linelim = 0;
                        editexp(sh, (*pp)->row, (*pp)->col);
                        linelim = -1;

                        // names of functions that are different in xlsx
                        static const char * names[][2] = {
                            {"@count", "count"}, {"@sum", "sum"}, {"@prod", "product"}, {"@avg", "average"},
                            {"@min", "min"}, {"@max", "max"}, {"@abs", "abs"}, {"@stddev", "stdev"}
                        };
                        char * strf, * formula = malloc(strlen(line) + 2);
                        sprintf(formula, "=%s", line);
                        size_t i;
                        for (i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
                            strf = str_replace(formula, names[i][0], names[i][1]);
                            free(formula);
                            formula = strf;
                        }
                        worksheet_write_formula(worksheet, row-1, col, formula, NULL);
                        worksheet_write_formula_num(worksheet, row-1, col, formula, NULL, (*pp)->v);
                        free(formula);

                        // If a numeric value exists
                    } else if ( (*pp)->flags & is_valid) {
                        worksheet_write_number(worksheet, row-1, col, (*pp)->v, format);

                    } else if ((*pp)->label) {
                        char * text = str_replace((*pp)->label, "\\\"", "\""); // that is how quotes are kept in the cells
                        worksheet_write_string(worksheet, row-1, col, text, format);
                        free(text);
                    }
                    /* TODO: handle hidden rows and columns? */
                }
            }
        sh->currow = 0;
        int_deleterow(sh, 0, 1); /* delete the added row */
        sh->currow = bkp_currow;

        sh = sh->next;
    }

    return workbook_close(workbook);
}
#endif
