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
 * \file file.c
 * \author Andrés G. Martinelli <andmarti@gmail.com>
 * \date 2017-07-18
 * \brief TODO Write a brief file description.
 */

#include "sc.h"
#include <pwd.h>
#include <sys/stat.h>
#include <time.h>
#include <utime.h>
#include <fcntl.h>
#include <signal.h>
#include <errno.h>
#include <limits.h>
#include <stdlib.h>
#include <ctype.h>   // for isalpha, isalnum
#include <string.h>
#include <unistd.h>
#include <wchar.h>
#include <sys/wait.h>

#ifndef NO_WORDEXP
#include <wordexp.h>
#endif

#include "conf.h"
#ifdef XLUA
#include "lua.h"
#endif
#include "maps.h"
#include "yank.h"
#include "cmds/cmds.h"
#include "file.h"
#include "marks.h"
#include "lex.h"
#include "format.h"
#include "interp.h"
#include "utils/string.h"
#include "utils/dictionary.h"
#include "cmds/cmds_edit.h"
#include "function.h"
#include "xmalloc.h"
#include "y.tab.h"
#include "formats/xlsx.h"
#include "formats/ods.h"
#include "formats/xls.h"
#include "tui.h"
#include "trigger.h"
#include "sheet.h"
#include "vmtbl.h"
#ifdef UNDO
#include "undo.h"
#endif


#ifdef HAVE_PTHREAD
#include <pthread.h>
extern pthread_t fthread;
extern int pthread_exists;
#endif

extern struct ent * freeents;
extern int yyparse(void);
extern int exit_app(int status);
extern struct session * session;

/**
 * \brief erasedb()
 * \details Erase the database of a sheet (tbl) and set it default values.
 * if _free is set we also free the memory of the ents alloc'ed in the tbl
 * \return none
 */
void erasedb(struct sheet * sheet, int _free) {
    int  r, c;

    for (c = 0; c < sheet->maxcols; c++) {
        sheet->fwidth[c] = DEFWIDTH;
        sheet->precision[c] = DEFPREC;
        sheet->realfmt[c] = DEFREFMT;
    }

    for (r = 0; r < sheet->maxrows; r++) {
        sheet->row_format[r] = 1;
        struct ent ** pp = ATBL(sheet, sheet->tbl, r, 0);
        for (c = 0; c++ < sheet->maxcols; pp++)
            if (*pp != NULL) {
                clearent(*pp);
                free_trigger(*pp);
                if (_free) {
                    free(*pp);
                    *pp = NULL;
                } else {
                  (*pp)->next = freeents;    /* save [struct ent] for reuse */
                  freeents = *pp;
                }
            }
    }

    sheet->maxrow = 0;
    sheet->maxcol = 0;

    clean_range();

    sheet->currow = sheet->curcol = 0;
}

int sheet_line = 0;                     // see sheet_line in file.h
static int loading_rc = 0;              // the next file that is read is the configuration one
static struct { int rows, cols, max_rows; } too_big; // size of the file that is loaded, if it does not fit in a sheet
static struct {
    int count;                          // commands and options of the sheet that were ignored
    int line;                           // the first one of them. a command is shown before an option
    int is_command;
    char name[64];
} ignored;

/**
 * \brief Take note of a command or option that a sheet can not have, to show it once the file is loaded
 * \param[in] name
 * \param[in] is_command 1 if it is a command. 0 if it is an option of SET
 * \return none
 */
void ignore_in_sheet(const char * name, int is_command) {
    if (ignored.count++ && ignored.is_command >= is_command) return;
    ignored.line = sheet_line;
    ignored.is_command = is_command;
    snprintf(ignored.name, sizeof(ignored.name), "%s", name);
}


/**
 * \brief Check if a cell of the file that is loaded can be in a sheet
 * \details If not, a warning is shown at the end of the load. It has to be called just for cells that have something
 * \param[in] row number of row in the file. 1 is the first one
 * \param[in] col number of column in the file. 1 is the first one
 * \param[in] max_rows number of rows that can be loaded
 * \return 1 if it can be loaded. 0 if not
 */
int fits_in_sheet(int row, int col, int max_rows) {
    if (row > max_rows && row > too_big.rows) too_big.rows = row;
    if (col > ABSMAXCOLS && col > too_big.cols) too_big.cols = col;
    too_big.max_rows = max_rows;
    return row <= max_rows && col <= ABSMAXCOLS;
}


/**
 * \brief Show a warning if the file that was loaded has more rows or columns than a sheet
 * \details Its name is kept, so it is not overwritten by mistake. See savefile()
 * \param[in] roman
 * \param[in] fname
 * \return none
 */
static void show_too_big(struct roman * roman, const char * fname) {
    if (too_big.rows || too_big.cols) roman->incomplete = strdup(fname);

    if (too_big.rows && too_big.cols)
        sc_error("Warning: the file has %d rows and %d columns, and just the first %d rows and %d columns were loaded",
            too_big.rows, too_big.cols, too_big.max_rows, ABSMAXCOLS);
    else if (too_big.rows)
        sc_error("Warning: the file has %d rows, and just the first %d were loaded", too_big.rows, too_big.max_rows);
    else if (too_big.cols)
        sc_error("Warning: the file has %d columns, and just the first %d were loaded", too_big.cols, ABSMAXCOLS);
}


/**
 * \brief Check if a line of a sc file is about a cell that is after the last row that a sheet can have
 * \details The file could have been written by a sc-im compiled with other MAXROWS
 * \param[in] s line of the file, as: let A70000 = 5
 * \return 1 if the line has to be ignored
 */
static int is_line_after_last_row(const char * s) {
    size_t command = strspn(s, "abcdefghijklmnopqrstuvwxyz");
    const char * cell = s + command + strspn(s + command, " ");
    size_t letters = 0;
    while (isalpha((unsigned char) cell[letters])) letters++;
    size_t digits = strspn(cell + letters, "0123456789");
    if (! command || s[command] != ' ' || letters < 1 || letters > 2 || digits < 1 || digits > 9) return 0;
    if (isalnum((unsigned char) cell[letters + digits]) || cell[letters + digits] == '_') return 0;

    int row = atoi(cell + letters);
    if (row < MAXROWS) return 0;
    // just these ones have the content of a cell
    if (! strncmp(s, "let ", 4) || ! strncmp(s, "label ", 6) || ! strncmp(s, "leftstring ", 11) || ! strncmp(s, "rightstring ", 12))
        fits_in_sheet(row + 1, 1, MAXROWS);
    return 1;
}


/**
 * \brief Show what was ignored in the sheet that was just read
 * \return none
 */
static void show_ignored() {
    if (! ignored.count) return;
    char more[32] = "";
    if (ignored.count > 1) snprintf(more, sizeof(more), " (and %d more)", ignored.count - 1);
    if (ignored.is_command)
        sc_error("Line %d: %s is not allowed in a sheet, so it was ignored%s", ignored.line, ignored.name, more);
    else // old versions wrote some of them. it does not wait for a key
        sc_info("Line %d: %s can not be set in a sheet. Set it in scimrc%s", ignored.line, ignored.name, more);
}


/**
 * \brief load rc config file
 * \return none
 */
void load_rc(void) {
    char rcpath[PATHLEN];
    char * home;

    if ((home = getenv("XDG_CONFIG_HOME"))) {
        char config_dir[PATHLEN-(sizeof CONFIG_FILE)];
        snprintf(config_dir, PATHLEN-(sizeof CONFIG_FILE), "%s/sc-im", home);
        mkdir(config_dir,0777);
        snprintf(rcpath, PATHLEN, "%s/%s", config_dir, CONFIG_FILE);
        loading_rc = 1;
        (void) readfile(rcpath, 0);
        loading_rc = 0;
    }
    /* Default to compile time if XDG_CONFIG_HOME not found */
    else if ((home = getenv("HOME"))) {
        char config_dir[PATHLEN];
        sprintf(config_dir, "%s/%s", home, CONFIG_DIR);
        mkdir(config_dir,0777);
        snprintf(rcpath, PATHLEN, "%s/%s/%s", home, CONFIG_DIR, CONFIG_FILE);
        loading_rc = 1;
        (void) readfile(rcpath, 0);
        loading_rc = 0;
    }
}


/**
 * \brief Check if a file exists
 * \details Check if a file exists.
 * \param[in] fname file name
 * \return 1 if file exists; 0 otherwise
 */
int file_exists(const char * fname) {
    FILE * file;
    if ((file = fopen(fname, "r"))) {
        fclose(file);
        return 1;
    }
    return 0;
}


/**
 * \brief Check if file has been modified since last save.
 * \details This function checks if a file suffered mods since it was open.
 * \return 0 if not modified; 1 if modified
 */
int modcheck() {
    struct roman * roman = session->cur_doc;
    if (roman->modflg && ! get_conf_int("nocurses")) {
        sc_error("File not saved since last change. Add '!' to force");
        return(1);
    }
    return 0;
}


/**
 * \brief Return the proper delimiter for delimiter separated files.
 * \details This function checks the type of a file as well as txtdelim conf value
 * \return one of , ; \t |
 */
char get_delim(char *type) {
    char delim = ',';
    if (!strcasecmp(type, "tsv") || !strcasecmp(type, "tab"))
        delim = '\t';

    if (get_conf_value("txtdelim") != NULL) {
        if (!strcasecmp(get_conf_value("txtdelim"), "\\t")) {
            delim = '\t';
        } else if (!strcasecmp(get_conf_value("txtdelim"), ",")) {
            delim = ',';
        } else if (!strcasecmp(get_conf_value("txtdelim"), ";")) {
            delim = ';';
        } else if (!strcasecmp(get_conf_value("txtdelim"), "|")) {
            delim = '|';
        }
    }
    return delim;
}


/**
 * \brief Check if a file name ends with an extension
 * \param[in] fname
 * \param[in] ext extension with its dot
 * \return 1 if so, and there is something before it
 */
static int has_extension(const char * fname, const char * ext) {
    size_t len = strlen(fname), len_ext = strlen(ext);
    return len > len_ext && ! strcasecmp(&fname[len - len_ext], ext);
}


static int is_markdown(const char * fname) {
    return has_extension(fname, ".md") || has_extension(fname, ".mkd") || has_extension(fname, ".markdown");
}


/**
 * \brief Set the name of the file of a doc
 * \details PATHLEN is always reserved, as savefile() can change it to a longer one
 * \param[in] roman
 * \param[in] fname
 * \return none
 */
static void set_doc_name(struct roman * roman, const char * fname) {
    char * name = malloc(PATHLEN);
    snprintf(name, PATHLEN, "%s", fname);
    if (roman->name != NULL) free(roman->name);
    roman->name = name;
}


/**
 * \brief Write the current doc to a file, in the format given by its extension
 * \param[in] curfile file name
 * \return 0 on success; -1 on error
 */
static int write_by_extension(char * curfile) {
    struct sheet * sh = session->cur_doc->cur_sh;

    // treat csv
    if (has_extension(curfile, ".csv")) {
        return export_delim(curfile, get_delim("csv"), 0, 0, sh->maxrow, sh->maxcol, 1);

    // treat tab
    } else if (has_extension(curfile, ".tsv") || has_extension(curfile, ".tab")) {
        return export_delim(curfile, '\t', 0, 0, sh->maxrow, sh->maxcol, 1);

    // treat txt. it is imported as csv too
    } else if (has_extension(curfile, ".txt")) {
        return export_delim(curfile, get_delim("txt"), 0, 0, sh->maxrow, sh->maxcol, 1);

    // treat markdown format
    } else if (is_markdown(curfile)) {
        return export_markdown(curfile, 0, 0, sh->maxrow, sh->maxcol);

    // treat xlsx format
    } else if (has_extension(curfile, ".xlsx")) {
#ifndef XLSX_EXPORT
        sc_error("XLSX export support not compiled in. Please save file in other extension.");
        return -1;
#else
        if (export_xlsx(curfile) != 0) {
            sc_error("File could not be saved");
            return -1;
        }
        sc_info("File \"%s\" written", curfile);
        return 0;
#endif

    // prevent saving files with ".ods" in its name
    } else if (has_extension(curfile, ".ods")) {
        sc_error("Cannot save \'%s\' file. ODS file saving is not yet supported.", curfile);
        return -1;

    // the same with ".xls": libxls can not write them (issue 625)
    } else if (has_extension(curfile, ".xls")) {
        sc_error("Cannot save \'%s\': XLS files can only be read. Save it as .xlsx", curfile);
        return -1;
    }

    // save in sc format
    return writefile(curfile, 1);
}


/**
 * \brief Handle the save file process
 * This function handles the save file process
 * \return 0 on OK; -1 on error
 */
int savefile() {
    struct roman * doc = session->cur_doc;
    char * curfile = doc->name;
    int force_rewrite = 0;
    int has_name = wcslen(inputline) > 2;  // a file name was passed. ex. ":w name"
    char name[BUFFERSIZE] = "";

#ifndef NO_WORDEXP
    size_t len;
    wordexp_t p;
#endif

    if ((curfile == NULL || ! curfile[0]) && wcslen(inputline) < 3) { // casos ":w" ":w!" ":x" ":x!"
        sc_error("There is no filename");
        return -1;
    }

    if (inputline[1] == L'!') force_rewrite = 1;

    if (has_name) {
        wcstombs(name, inputline, BUFFERSIZE);
        del_range_chars(name, 0, 1 + force_rewrite);

#ifndef NO_WORDEXP
        int rc;
        if ((rc = wordexp(name, &p, WRDE_NOCMD)) != 0) {
            sc_error("Failed expanding filepath: %s", worderror(rc));
            return -1;
        }
        if (p.we_wordc < 1) {
            sc_error("There is no filename");
            wordfree(&p);
            return -1;
        }
        if ((len = strlen(p.we_wordv[0])) >= sizeof(name)) {
            sc_error("File path too long");
            wordfree(&p);
            return -1;
        }
        memcpy(name, p.we_wordv[0], len+1);
        wordfree(&p);
#endif

        // add sc extension if not present.
        // this goes before checking if the file exists, and looks just at the
        // file name: a dot in a directory is not an extension.
        char * base = strrchr(name, '/');
        base = base == NULL ? name : base + 1;
        if (strchr(base, '.') == NULL) {
            if (strlen(name) + strlen(".sc") >= PATHLEN) {
                sc_error("File path too long");
                return -1;
            }
            strcat(name, ".sc");
        }

        if (! force_rewrite && file_exists(name)) {
            sc_error("File already exists. Use \"!\" to force rewrite.");
            return -1;
        }

#ifdef AUTOBACKUP
        // check if backup of newfilename exists.
        // if it exists and no '!' is set, return.
        if ((curfile == NULL || ! strlen(curfile)) && backup_exists(name) && ! force_rewrite) {
            sc_error("Backup file of %s exists. Use \"!\" to force the write process.", name);
            return -1;
        }
#endif
    } else
        strcpy(name, curfile);

    int is_incomplete = doc->incomplete != NULL && ! strcmp(name, doc->incomplete);
    if (is_incomplete && ! force_rewrite) {
        sc_error("The file was not loaded completely. Use \"!\" to overwrite it, and lose the rest");
        return -1;
    }

    if (write_by_extension(name) < 0) return -1;

    if (is_incomplete) { // what is loaded is now the whole file
        free(doc->incomplete);
        doc->incomplete = NULL;
    }

    // the file is safe on disk. only now we can forget about the backups
#ifdef AUTOBACKUP
    if (curfile != NULL && strlen(curfile) && backup_exists(curfile)) remove_backup(curfile);
    if (backup_exists(name)) remove_backup(name);
#endif

    set_doc_name(doc, name);
    doc->modflg = 0;
#ifdef UNDO
    undo_mark_saved();
#endif
    return 0;
}


/**
 * \brief Write current Doc(roman) to file in (.sc) sc-im format
 * \details Write a file. Receives parameter range and file name.
 * \param[in] fname file name
 * \param[in] r0
 * \param[in] c0
 * \param[in] rn
 * \param[in] cn
 * \param[in] verbose
 *
 * \return 0 on success; -1 on error
 */
int writefile(char * fname, int verbose) {
    FILE * f = NULL;
    char path[PATHLEN];
    char target[PATH_MAX];
    char tmpname[PATH_MAX + 16];
    struct stat st;
    int pid = 0, fd, exists, err = 0;
    int use_tmp = 0;

    (void) strcpy(path, fname);

    if (verbose) sc_info("Writing file \"%s\"...", fname);

    // Write to a temporary file and rename it when it is complete, so that an
    // error or a crash in the middle does not destroy the previous version.
    if (*path != '|' && *path != ' ' && findhome(path) != NULL) {
        // follow symlinks, so we replace the file and not the link
        if (realpath(path, target) == NULL) strcpy(target, path);
        exists = stat(target, &st) == 0;

        // The file is written in place when replacing it would lose something:
        // devices, pipes, files with hard links or that belong to other user.
        if (! exists || (S_ISREG(st.st_mode) && st.st_nlink == 1 && st.st_uid == geteuid() && access(target, W_OK) == 0)) {
            snprintf(tmpname, sizeof(tmpname), "%s.XXXXXX", target);
            if ((fd = mkstemp(tmpname)) != -1) {
                mode_t mask = umask(0);
                umask(mask);
                if (exists && st.st_gid != getegid() && fchown(fd, -1, st.st_gid) != 0) {
                    // cannot keep the group of the file
                    close(fd);
                    unlink(tmpname);
                } else if (fchmod(fd, exists ? st.st_mode & 07777 : 0666 & ~mask) != 0 || (f = fdopen(fd, "w")) == NULL) {
                    close(fd);
                    unlink(tmpname);
                } else
                    use_tmp = 1;
            }
        }
    }

    if (f == NULL && (f = openfile(path, &pid, NULL)) == NULL) {
        if (verbose) sc_error("Can't create file \"%s\"", fname);
        return -1;
    }

    // traverse sheets of the current doc and save the data to file
    write_fd(f, session->cur_doc);

    if (use_tmp) {
        if (fflush(f) != 0 || ferror(f) || fsync(fileno(f)) != 0) err = errno ? errno : EIO;
        if (fclose(f) != 0 && ! err) err = errno;
        if (! err && rename(tmpname, target) != 0) err = errno;
        if (err) unlink(tmpname);
    } else if (closefile(f, pid, 0) != 0)
        err = errno ? errno : EIO;

    if (err) {
        if (verbose) sc_error("File \"%s\" could not be saved: %s", fname, strerror(err));
        return -1;
    }

    if (! pid && verbose) sc_info("File \"%s\" written", fname);

    return 0;
}


/**
 * \brief write_fd()
 * \details traverse sheets of the given Doc and save the data to file
 *
 * \param[in] f file pointer
 * \param[in] r0
 * \param[in] c0
 * \param[in] rn
 * \param[in] cn
 *
 * \return none
 */
void write_fd(FILE * f, struct roman * doc) {
    struct ent **pp;
    int r, c;

    (void) fprintf(f, "# This data file was generated by the Spreadsheet Calculator Improvised (sc-im)\n");
    (void) fprintf(f, "# You almost certainly shouldn't edit it.\n\n");
    print_options(f);
    for (c = 0; c < COLFORMATS; c++)
        if (colformat[c])
            (void) fprintf (f, "format %d = \"%s\"\n", c, colformat[c]);

    // colors that the sheet had. before the cells, as they can use the ones that are defined here
    for (c = 0; c < doc->n_colors; c++)
        fprintf(f, "%s\n", doc->colors[c]);

    //create sheets
    struct sheet * sh = doc->first_sh;
    while (sh != NULL) {
        fprintf (f, "newsheet \"%s\"\n", sh->name);
        sh = sh->next;
    }

    //traverse sheets
    sh = doc->first_sh;
    while (sh != NULL) {
        fprintf (f, "movetosheet \"%s\"\n", sh->name);

        // save off screen values
        fprintf (f, "offscr_sc_cols %d\n", sh->offscr_sc_cols);
        fprintf (f, "offscr_sc_rows %d\n", sh->offscr_sc_rows);
        fprintf (f, "nb_frozen_rows %d\n", sh->nb_frozen_rows);
        fprintf (f, "nb_frozen_cols %d\n", sh->nb_frozen_cols);
        fprintf (f, "nb_frozen_screenrows %d\n", sh->nb_frozen_screenrows);
        fprintf (f, "nb_frozen_screencols %d\n", sh->nb_frozen_screencols);

        for (c = 0; c <= sh->maxcol; c++)
            if (sh->fwidth[c] != DEFWIDTH || sh->precision[c] != DEFPREC || sh->realfmt[c] != DEFREFMT)
                (void) fprintf (f, "format %s %d %d %d\n", coltoa(c), sh->fwidth[c], sh->precision[c], sh->realfmt[c]);

        for (r = 0; r <= sh->maxrow; r++)
            if (sh->row_format[r] != 1)
                (void) fprintf (f, "format %d %d\n", r, sh->row_format[r]);

        // new implementation of hidecol. group by ranges
        for (c = 0; c <= sh->maxcol; c++) {
            int c_aux = c;
            if ( sh->col_hidden[c] && c <= sh->maxcol && ( c == 0 || ! sh->col_hidden[c-1] )) {
                while (c_aux <= sh->maxcol && sh->col_hidden[c_aux])
                    c_aux++;
                fprintf(f, "hidecol %s", coltoa(c));
                if (c_aux-1 != c) {
                    fprintf(f, ":%s\n", coltoa(c_aux-1));
                    c = c_aux-1;
                } else
                    fprintf(f, "\n");
            }
        }

        // new implementation of hiderow. group by ranges
        for (r = 0; r <= sh->maxrow; r++) {
            int r_aux = r;
            if ( sh->row_hidden[r] && r <= sh->maxrow && ( r == 0 || ! sh->row_hidden[r-1] )) {
                while (r_aux <= sh->maxrow && sh->row_hidden[r_aux])
                    r_aux++;
                fprintf(f, "hiderow %d", r);
                if (r_aux-1 != r) {
                    fprintf(f, ":%d\n", r_aux-1);
                    r = r_aux-1;
                } else
                    fprintf(f, "\n");
            }
        }

        // frozen cols. group by ranges
        for (c = 0; c <= sh->maxcol; c++) {
            int c_aux = c;
            if (sh->col_frozen[c] && c <= sh->maxcol && (c == 0 || ! sh->col_frozen[c-1])) {
                while (c_aux <= sh->maxcol && sh->col_frozen[c_aux]) c_aux++;
                fprintf(f, "freeze %s", coltoa(c));
                if (c_aux-1 != c) {
                    fprintf(f, ":%s\n", coltoa(c_aux-1));
                    c = c_aux-1;
                } else
                    fprintf(f, "\n");
            }
        }

        // frozen rows. group by ranges
        for (r = 0; r <= sh->maxrow; r++) {
            int r_aux = r;
            if (sh->row_frozen[r] && r <= sh->maxrow && (r == 0 || ! sh->row_frozen[r-1])) {
                while (r_aux <= sh->maxrow && sh->row_frozen[r_aux]) r_aux++;
                fprintf(f, "freeze %d", r);
                if (r_aux-1 != r) {
                    fprintf(f, ":%d\n", r_aux-1);
                    r = r_aux-1;
                } else
                    fprintf(f, "\n");
            }
        }

        write_cells(f, doc, sh, 0, 0, sh->maxrow, sh->maxcol, 0, 0);

        struct custom_color * cc;
        for (r = 0; r <= sh->maxrow; r++) {
            pp = ATBL(sh, sh->tbl, r, 0);
            for (c = 0; c <= sh->maxcol; c++, pp++)
                if (*pp) {
                    // Write ucolors
                    if ((*pp)->ucolor != NULL) {
                        char strcolorbuf[BUFFERSIZE];
                        char * strcolor = strcolorbuf;
                        strcolor[0] = 0;
                        strcolor[1] = 0;

                        // decompile int value of color to its string description
                        if ((*pp)->ucolor->fg != NONE_COLOR) {
                            /* stock ncurses colors are 0..WHITE(7); custom color N
                             * is stored as 7+N, so the first custom color is 8 and
                             * must not fall into the stock-color decompile path */
                            if ((*pp)->ucolor->fg <= WHITE) {
                                linelim=0;
                                struct enode * e = new((*pp)->ucolor->fg, (struct enode *)0, (struct enode *)0);
                                decompile(e, 0);
                                uppercase(line);
                                del_char(line, 0);
                                sprintf(strcolor, " fg=%.*s", BUFFERSIZE-5, &line[0]);
                                free(e);
                            } else if ((cc = get_custom_color_by_number((*pp)->ucolor->fg - 7)) != NULL) {
                                sprintf(strcolor, " fg=%.*s", BUFFERSIZE-5, cc->name);
                            }
                        }

                        if ((*pp)->ucolor->bg != NONE_COLOR) {
                            if ((*pp)->ucolor->bg <= WHITE) {
                                linelim=0;
                                struct enode * e = new((*pp)->ucolor->bg, (struct enode *)0, (struct enode *)0);
                                decompile(e, 0);
                                uppercase(line);
                                del_char(line, 0);
                                sprintf(strcolor + strlen(strcolor), " bg=%.*s", BUFFERSIZE-5, &line[0]);
                                free(e);
                            } else if ((cc = get_custom_color_by_number((*pp)->ucolor->bg - 7)) != NULL) {
                                sprintf(strcolor + strlen(strcolor), " bg=%.*s", BUFFERSIZE-5, cc->name);
                            }
                        }

                        if ((*pp)->ucolor->bold)      sprintf(strcolor + strlen(strcolor), " bold=1");
                        if ((*pp)->ucolor->italic)    sprintf(strcolor + strlen(strcolor), " italic=1");
                        if ((*pp)->ucolor->dim)       sprintf(strcolor + strlen(strcolor), " dim=1");
                        if ((*pp)->ucolor->reverse)   sprintf(strcolor + strlen(strcolor), " reverse=1");
                        if ((*pp)->ucolor->standout)  sprintf(strcolor + strlen(strcolor), " standout=1");
                        if ((*pp)->ucolor->underline) sprintf(strcolor + strlen(strcolor), " underline=1");
                        if ((*pp)->ucolor->blink)     sprintf(strcolor + strlen(strcolor), " blink=1");

                        // Remove the leading space
                        strcolor++;

                        // previous implementation
                        //(void) fprintf(f, "cellcolor %s%d \"%s\"\n", coltoa((*pp)->col), (*pp)->row, strcolor);

                        // new implementation
                        // by row, store cellcolors grouped by ranges
                        int c_aux = c;
                        struct ucolor * u = (*pp)->ucolor;
                        struct ucolor * a = NULL;
                        if ( c > 0 && *ATBL(sh, sh->tbl, r, c-1) != NULL)
                            a = (*ATBL(sh, sh->tbl, r, c-1))->ucolor;

                        if ( *strcolor != '\0' && (u != NULL) && (c <= sh->maxcol) && ( c == 0 || ( a == NULL ) || ( a != NULL && ! same_ucolor( a, u ) ))) {
                            while (c_aux <= sh->maxcol && *ATBL(sh, sh->tbl, r, c_aux) != NULL && same_ucolor( (*ATBL(sh, sh->tbl, r, c_aux))->ucolor, (*pp)->ucolor ))
                                c_aux++;
                            fprintf(f, "cellcolor %s%d", coltoa((*pp)->col), (*pp)->row);
                            if (c_aux-1 != (*pp)->col)
                                fprintf(f, ":%s%d \"%s\"\n", coltoa(c_aux-1), (*pp)->row, strcolor);
                            else
                                fprintf(f, " \"%s\"\n", strcolor);
                        }

                    }

                    /* if ((*pp)->nrow >= 0) {
                       (void) fprintf(f, "addnote %s ", v_name((*pp)->row, (*pp)->col));
                       (void) fprintf(f, "%s\n", r_name((*pp)->nrow, (*pp)->ncol, (*pp)->nlastrow, (*pp)->nlastcol));
                       } */

                    // padding
                    // previous implementation
                    //if ((*pp)->pad)
                    //    (void) fprintf(f, "pad %d %s%d\n", (*pp)->pad, coltoa((*pp)->col), (*pp)->row);
                    // new implementation
                    int r_aux = r;
                    if ( (*pp)->pad  && r <= sh->maxrow && ( r == 0 || (*ATBL(sh, sh->tbl, r-1, c) == NULL) ||
                                (*ATBL(sh, sh->tbl, r-1, c) != NULL && ((*ATBL(sh, sh->tbl, r-1, c))->pad != (*pp)->pad)) )) {
                        while (r_aux <= sh->maxrow && *ATBL(sh, sh->tbl, r_aux, c) != NULL && (*pp)->pad == (*ATBL(sh, sh->tbl, r_aux, c))->pad )
                            r_aux++;
                        fprintf(f, "pad %d %s%d", (*pp)->pad, coltoa((*pp)->col), (*pp)->row);
                        if (r_aux-1 != (*pp)->row)
                            fprintf(f, ":%s%d\n", coltoa((*pp)->col), r_aux-1);
                        else
                            fprintf(f, "\n");
                    }
                }
        }

        // write locked cells
        // lock should be stored after any other command
        for (r = 0; r <= sh->maxrow; r++) {
            pp = ATBL(sh, sh->tbl, r, 0);
            for (c = 0; c <= sh->maxcol; c++, pp++)
                if (*pp) {
                    // previous implementation
                    //if ((*pp)->flags & is_locked)
                    //    (void) fprintf(f, "lock %s%d\n", coltoa((*pp)->col), (*pp)->row);
                    // new implementation
                    int c_aux = c;
                    if ( (*pp)->flags & is_locked && c <= sh->maxcol && ( c == 0 || *ATBL(sh, sh->tbl, r, c-1) == NULL || ! ((*ATBL(sh, sh->tbl, r, c-1))->flags & is_locked) )) {
                        while (c_aux <= sh->maxcol && *ATBL(sh, sh->tbl, r, c_aux) != NULL && (*ATBL(sh, sh->tbl, r, c_aux))->flags & is_locked )
                            c_aux++;
                        fprintf(f, "lock %s%d", coltoa((*pp)->col), (*pp)->row);
                        if (c_aux-1 != (*pp)->col)
                            fprintf(f, ":%s%d\n", coltoa(c_aux-1), (*pp)->row);
                        else
                            fprintf(f, "\n");
                    }
                }
        }

        /*
         * Don't try to combine these into a single fprintf().  v_name() has
         * a single buffer that is overwritten on each call, so the first part
         * needs to be written to the file before making the second call.
         */

        if((sh->next == NULL) && strcmp(sh->name,doc->cur_sh->name) != 0){
            fprintf(f, "movetosheet \"%s\"\n", doc->cur_sh->name);
            fprintf(f, "goto %s", v_name(doc->cur_sh->currow, doc->cur_sh->curcol));
        fprintf(f, "\n");
        } else {
        //fprintf(f, " %s\n", v_name(strow, stcol));
        fprintf(f, "goto %s", v_name(sh->currow, sh->curcol));
        //fprintf(f, " %s\n", v_name(strow, stcol));
        fprintf(f, "\n");
        }
        sh = sh->next;
    }
    // write marks of document
    write_marks(f);

}


/**
 * \brief write_marks()
 * \param[in] f file pointer
 * \return none
 */
void write_marks(FILE * f) {
    int i;
    struct mark * m;

    for ( i='A'; i<='z'; i++ ) {
        if (i > 'Z' && i < 'a') continue;
        m = get_mark(i);

        // m->rng should never be NULL if both m->col and m->row are -1 !!
        if ( m->row == -1 && m->col == -1) {
            fprintf(f, "mark %c \"%s\" %s%d ", i, m->sheet->name, coltoa(m->rng->tlcol), m->rng->tlrow);
            fprintf(f, "%s%d\n", coltoa(m->rng->brcol), m->rng->brrow);
        } else if (m->sheet != NULL) {
            fprintf(f, "mark %c \"%s\" %s%d\n", i, m->sheet->name, coltoa(m->col), m->row);
        }
    }
    return;
}


/**
 * \brief write_cells()
 * \param[in] struct roman * doc
 * \param[in] struct sheet * sh
 * \param[in] r0
 * \param[in] f file pointer
 * \param[in] r0
 * \param[in] c0
 * \param[in] rn
 * \param[in] cn
 * \param[in] dr
 * \param[in[ dc
 * \return none
 */
void write_cells(FILE * f, struct roman * doc, struct sheet * sh, int r0, int c0, int rn, int cn, int dr, int dc) {
    struct ent ** pp;
    int r, c;
    char * dpointptr;

    int mf = doc->modflg;
    if (dr != r0 || dc != c0) {
        //yank_area(r0, c0, rn, cn);
        rn += dr - r0;
        cn += dc - c0;
        //rs = sh->currow;
        //cs = sh->curcol;
        sh->currow = dr;
        sh->curcol = dc;
    }
    //if (Vopt) valueize_area(dr, dc, rn, cn);
    for (r = dr; r <= rn; r++) {
        pp = ATBL(sh, sh->tbl, r, dc);
        for (c = dc; c <= cn; c++, pp++)
            if (*pp) {
                if ((*pp)->label || (*pp)->flags & is_strexpr) {
                    edits(sh, r, c, 1);
                    (void) fprintf(f, "%s\n", line);
                }
                if ((*pp)->flags & is_valid) {
                //if ((*pp)->flags & is_valid || (*pp)->expr) { // for #541
                    editv(sh, r, c);
                    dpointptr = strchr(line, dpoint);
                    if (dpointptr != NULL)
                        *dpointptr = '.';
                    (void) fprintf(f, "%s\n", line);
                }
                if ((*pp)->format) {
                    editfmt(sh, r, c);
                    (void) fprintf(f, "%s\n",line);
                }
                if ((*pp)->trigger != NULL) {
                    struct trigger * t = (*pp)->trigger;
                    char * mode = NULL;
                    if ((t->flag & (TRG_READ | TRG_WRITE)) == (TRG_READ | TRG_WRITE)) mode = "RW";
                    else if (t->flag & TRG_WRITE) mode = "W";
                    else if (t->flag & TRG_READ) mode = "R";
                    char * type = NULL;
                    if (t->flag & TRG_LUA) type = "LUA";
                    else type = "C";
                    fprintf(f, "trigger %s%d \"mode=%s type=%s file=%s function=%s\"\n", coltoa(c), r, mode, type, t->file, t->function);
                }
            }
    }
    // restore modflg just in case
    doc->modflg = mf;
}


/**
 * \brief Try to open a spreadsheet file.
 *
 * \param[in] fname file name
 * \param[in] eraseflg
 *
 * \return
 * SC_READFILE_SUCCESS if we could load the file,
 * SC_READFILE_ERROR if we failed,
 * SC_READFILE_DOESNTEXIST if the file doesn't exist.
 */
sc_readfile_result readfile(char * fname, int eraseflg) {
    // everything but the configuration file is a sheet, no matter its name
    int is_sheet = ! loading_rc;
    loading_rc = 0;
    struct roman * roman = session->cur_doc;
    char * curfile = roman->name;
    if (! strlen(fname)) return 0;
    roman->loading = 1;
    too_big.rows = too_big.cols = 0;
#ifdef XLUA
    forget_missing_scripts();
#endif
    free(roman->incomplete);
    roman->incomplete = NULL;

#ifdef AUTOBACKUP
    // Check if curfile is set and backup exists..
    if (str_in_str(fname, CONFIG_FILE) == -1 && strlen(curfile) &&
    backup_exists(curfile) && strcmp(fname, curfile)) {
        if (roman->modflg) {
            // TODO - force load with '!' ??
            sc_error("There are changes unsaved. Cannot load file: %s", fname);
            roman->loading = 0;
            return SC_READFILE_ERROR;
        }
        remove_backup(curfile);
    }
    // Check if fname is set and backup exists..
    if (backup_exists(fname)) {
        wchar_t msg[BUFFERSIZE];
        swprintf(msg, BUFFERSIZE,
        // TODO - Open backup readonly ??
        L"Backup of %s file exists. Do you want to (E)dit the file and remove the backup, (R)ecover the backup or (Q)uit: ", fname);
        wchar_t t = ui_query_opt(msg, L"qerQER");
        switch (t) {
            case L'q':
            case L'Q':
                roman->loading = 0;
                extern int shall_quit;
                shall_quit = 1;
                return SC_READFILE_ERROR;
                break;
            case L'e':
            case L'E':
                remove_backup(fname);
                break;
            case L'r':
            case L'R':
                ;
                int len = strlen(fname);
                if (!len) return 0;
                char * pstr = strrchr(fname, '/');
                int pos = pstr == NULL ? -1 : pstr - fname;
                char bkpname[len+6];
                strcpy(bkpname, fname);
                add_char(bkpname, '.', pos+1);
                sprintf(bkpname + strlen(bkpname), ".bak");
                remove(fname);
                rename(bkpname, fname);
                break;
        }
    }
#endif

    // Check if file is a correct format
    int len = strlen(fname);
    if ((len >= 3 && ! strcmp( & fname[len-3], ".sc")) ||
        (len >= strlen(CONFIG_FILE) && ! strcasecmp( & fname[len-strlen(CONFIG_FILE)], CONFIG_FILE))) {
        // pass

    // It is a new file. It will be created when saving it
    } else if (access(fname, F_OK) != 0) {
        set_doc_name(roman, fname);
        roman->loading = 0;
        return SC_READFILE_DOESNTEXIST;

    } else {
        // If the file is of other format, we import it
        int res = -1;

        if (has_extension(fname, ".xlsx")) {
            #ifndef XLSX
            sc_error("XLSX import support not compiled in");
            #else
            res = open_xlsx(fname, "UTF-8");
            //TODO we should EvalAll here
            #endif

        } else if (has_extension(fname, ".ods")) {
            #ifndef ODS
            sc_error("ODS import support not compiled in");
            #else
            res = open_ods(fname, "UTF-8");
            #endif

        } else if (has_extension(fname, ".xls")) {
            #ifndef XLS
            sc_error("XLS import support not compiled in");
            #else
            res = open_xls(fname, "UTF-8");
            #endif

        // delimited text file
        } else if (has_extension(fname, ".csv") || has_extension(fname, ".tsv") ||
                   has_extension(fname, ".tab") || has_extension(fname, ".txt")) {
            res = import_csv(fname, get_delim(&fname[len-3])); // csv tsv tab txt delim import

        } else if (is_markdown(fname)) {
            res = import_markdown(fname);

        } else {
            sc_info("\"%s\" is not a sc-im compatible file", fname);
        }

        if (res >= 0) show_too_big(roman, fname);
        roman->loading = 0;
        if (res < 0) return SC_READFILE_ERROR;
        set_doc_name(roman, fname);
        roman->modflg = 0;
        return SC_READFILE_SUCCESS;
    }

    // We open an 'sc' format file
    // open fname for reading
    register FILE * f;
    char save[PATHLEN];
    if (*fname == '\0') fname = curfile;
    (void) strcpy(save, fname);
    f = fopen(save, "r");
    if (f == NULL) {
        roman->loading = 0;
        if (strstr(save, "scimrc") == NULL) set_doc_name(roman, save);
        return SC_READFILE_DOESNTEXIST;
    }

    if (eraseflg) erasedb(roman->cur_sh, 0); //TODO handle file

    char * file_line = NULL;
    size_t file_line_size = 0;
    hold_external++; // all is evaluated below, once the file is loaded
    int nline = 0;
    ignored.count = 0;
    while (! brokenpipe && getline(&file_line, &file_line_size, f) != -1) {
        line_reserve(strlen(file_line) + 1);
        strcpy(line, file_line);
        linelim = 0;
        nline++;
        sheet_line = is_sheet ? nline : 0;
        if (line[0] != '#' && ! (is_sheet && is_line_after_last_row(line)) && ! refers_to_missing_sheet(line)) (void) yyparse();
    }
    sheet_line = 0;
    free(file_line);
    fclose(f);
    hold_external--;
    show_ignored();
    show_too_big(roman, save);

    roman->loading = 0;
    linelim = -1;
    if (eraseflg) {
        cellassign = 0;
    }
    if (strstr(save, "scimrc") == NULL) set_doc_name(roman, save);
    EvalAll();
    roman->modflg = 0;
    return SC_READFILE_SUCCESS;
}


/**
 * \brief Expand a ~ in path to the user's home directory
 * \param[in] path
 * \return path
 */
char * findhome(char * path) {
    static char * HomeDir = NULL;

    if (* path == '~') {
        char * pathptr;
        char tmppath[PATHLEN];

        if (HomeDir == NULL) {
            HomeDir = getenv("HOME");
            if (HomeDir == NULL)
                HomeDir = "/";
        }
        pathptr = path + 1;
        if ((* pathptr == '/') || (* pathptr == '\0'))
            strcpy(tmppath, HomeDir);
        else {
            struct passwd * pwent;
            char * namep;
            char name[50];

            namep = name;
            while ((*pathptr != '\0') && (*pathptr != '/'))
                *(namep++) = *(pathptr++);
            *namep = '\0';
            if ((pwent = getpwnam(name)) == NULL) {
                (void) sprintf(path, "Can't find user %s", name);
                return (NULL);
            }
            strcpy(tmppath, pwent->pw_dir);
        }
        strcat(tmppath, pathptr);
        strcpy(path, tmppath);
    }
    return (path);
}


/**
 * \brief Open the input or output file
 * \details Open the input or output file, setting up a pipe if needed.
 * \param[in] fname file name
 * \param[in] rpid
 * \param[in] rfd
 * \return file pointer
 */
FILE * openfile(char *fname, int *rpid, int *rfd) {
    int pipefd[4];
    int pid;
    FILE *f;
    char *efname;

    while (*fname && (*fname == ' '))    // Skip leading blanks
        fname++;

    if (*fname != '|') {                 // Open file if not pipe
        *rpid = 0;
        if (rfd != NULL)
            *rfd = 1;                    // Set to stdout just in case

        efname = findhome(fname);
        return (fopen(efname, rfd == NULL ? "w" : "r"));
    }

    fname++;                             // Skip |
    efname = findhome(fname);
    if (pipe(pipefd) < 0 || (rfd != NULL && pipe(pipefd+2) < 0)) {
        sc_error("Can't make pipe to child");
        *rpid = 0;
        return (0);
    }

    //deraw(rfd==NULL);

    if ((pid=fork()) == 0) {             // if child
        (void) close(0);                 // close stdin
        (void) close(pipefd[1]);
        (void) dup(pipefd[0]);           // connect to first pipe
        if (rfd != NULL) {               // if opening for read
            (void) close(1);             // close stdout
            (void) close(pipefd[2]);
            (void) dup(pipefd[3]);       // connect to second pipe
        }
        (void) signal(SIGINT, SIG_DFL);  // reset
        execl("/bin/sh", "sh", "-c", efname, 0, (char *) NULL);
        exit (-127);
    } else {                             // else parent
        *rpid = pid;
        if ((f = fdopen(pipefd[(rfd==NULL?1:2)], rfd==NULL?"w":"r")) == NULL) {
            (void) kill(pid, 9);
            sc_error("Can't fdopen %sput", rfd==NULL?"out":"in");
            (void) close(pipefd[1]);
            if (rfd != NULL)
                (void) close(pipefd[3]);
            *rpid = 0;
            return (0);
        }
    }
    (void) close(pipefd[0]);
    if (rfd != NULL) {
        (void) close(pipefd[3]);
        *rfd = pipefd[1];
    }
    return (f);
}

/**
 * \brief Close a file opened by openfile()
 * \details Close a file opened by openfile(). If process, wait for return
 * \param[in] f file pointer
 * \param[in] pid
 * \param[in] rfd
 * \return 0 on success; -1 if something could not be written
 */
int closefile(FILE *f, int pid, int rfd) {
    int temp;
    int err = ferror(f);
    wint_t wi;

    if (fclose(f) != 0) err = 1;
    if (pid) {
        while (pid != wait(&temp)) //;
        if (rfd==0) {
            printf("Press any key to continue ");
            fflush(stdout);
#ifdef NCURSES
            cbreak();
#endif
            ui_getch_b(&wi);
        } else {
            close(rfd);
#ifdef NCURSES
            if (! get_conf_int("nocurses")) {
                cbreak();
                nonl();
                noecho ();
            }
#endif
        }
    }
    if (brokenpipe) {
        sc_error("Broken pipe");
        brokenpipe = FALSE;
        err = 1;
    }
    return err ? -1 : 0;
}


/**
 * \brief TODO <brief function description>
 * \param[in] f file pointer
 * \return none
 */
void print_options(FILE *f) {
    if (
            ! optimize &&
            ! rndtoeven &&
            calc_order == BYROWS &&
            prescale == 1.0
       )
        return; // No reason to do this

    (void) fprintf(f, "set");
    if (optimize)              (void) fprintf(f," optimize");
    if (rndtoeven)             (void) fprintf(f, " rndtoeven");
    if (calc_order != BYROWS ) (void) fprintf(f, " bycols");
    if (prescale != 1.0)       (void) fprintf(f, " prescale");
    // external_functions is not saved: a sheet can not enable it. see set_protected()
    (void) fprintf(f, "\n");
}


/**
 * \brief Get the next field of a line of a csv file
 * \details If the field is between double quotes, it can have delimiters inside, and each quote of the
 * text is written twice: "7194 ""O"" St". There can be spaces before the first quote (issue 816).
 * \param[in,out] pos beginning of the field. It is moved to the next one, or to the end of the line
 * \param[in] d delimiter
 * \return the text of the field. It is written over the line, so it must not be freed
 */
static char * next_csv_field(char ** pos, char d) {
    char * in = *pos, * field, * out;

    while (*in == ' ') in++;
    if (*in != '"') in = *pos;
    field = out = in;

    if (*in == '"') {
        in++;
        while (*in != '\0' && (*in != '"' || *(in+1) == '"')) {
            if (*in == '"') in++;
            *out++ = *in++;
        }
        if (*in == '"') in++;
    }
    while (*in != '\0' && *in != d) *out++ = *in++; // not quoted, or something after the last quote
    *pos = *in == '\0' ? in : in + 1;
    *out = '\0';
    return field;
}


/**
 * \brief Set the text of a cell when importing a file
 * \details The command is built in line, as it has no limit of length
 * \param[in] r
 * \param[in] c
 * \param[in] text it can have double quotes
 * \return none
 */
void import_text(int r, int c, const char * text) {
    linelim = 0;
    line_add_str("label ");
    line_add_str(v_name(r, c));
    line_add_char('=');
    line_add_quoted(text);
    linelim = 0;
    yyparse();
    linelim = -1;
}


/**
 * \brief Set the number or the numeric formula of a cell when importing a file
 * \param[in] r
 * \param[in] c
 * \param[in] number as it is written in the file, so it does not lose digits
 * \return none
 */
void import_number(int r, int c, const char * number) {
    linelim = 0;
    line_add_str("let ");
    line_add_str(v_name(r, c));
    line_add_char('=');
    line_add_str(number);
    linelim = 0;
    yyparse();
    linelim = -1;
}


/**
 * \brief Import csv to sc
 * \param[in] fname file name
 * \param[in] d = delim character
 * \return 0 on success; -1 on error
 */
int import_csv(char * fname, char d) {
    struct roman * roman = session->cur_doc;
    FILE * f;
    int r = 0, c = 0, cf = 0;
    char * line_in = NULL;
    size_t size = 0;

    if ((f = fopen(fname , "r")) == NULL) {
        sc_error("Can't read file \"%s\"", fname);
        return -1;
    }

    // Check the numbers of lines in file
    int max_lines = count_lines(f);
    rewind(f);

    int i=0;

    // CSV file traversing
    while (getline(&line_in, &size, f) != -1) {
        // show file loading progress
        if (++i % 10 == 0 ) sc_info("loading line %d of %d", i, max_lines);

        line_in[strcspn(line_in, "\r\n")] = '\0'; // the file could have DOS eol

        char * pos = line_in;
        c = 0;
        while (*pos != '\0') {
            char * field = next_csv_field(&pos, d);

            if (*field != '\0' && fits_in_sheet(r + 1, c + 1, MAXROWS)) {
                if (isnumeric(field) && ! get_conf_int("import_delimited_to_text")) import_number(r, c, field);
                else import_text(r, c, field);
            }
            if (++c > cf) cf = c;
        }

        r++;
    }
    free(line_in);
    roman->cur_sh->maxrow = (r > MAXROWS ? MAXROWS : r) - 1;
    roman->cur_sh->maxcol = (cf > ABSMAXCOLS ? ABSMAXCOLS : cf) - 1;

    auto_fit(roman->cur_sh, 0, roman->cur_sh->maxcols - 1, DEFWIDTH);

    fclose(f);

    EvalAll();
    return 0;
}


/**
 * \brief Import Markdown to sc
 * \param[in] fname file name
 * \param[in] d
 * \return 0 on success; -1 on error
 */
int import_markdown(char * fname) {
    struct roman * roman = session->cur_doc;
    register FILE * f;
    int r = 0, c = 0, cf = 0;
    wchar_t line_interp[FBUFLEN] = L"";
    wchar_t line_interp_align[FBUFLEN] = L"";
    char * token;

    //int pipe = 0; // if value has '"'. ex: 12,"1234,450.00",56
    int rownr = 0;
    char d = '|';
    char delim[2] = ""; //strtok receives a char *, not a char
    add_char(delim, d, 0);
    //    int linenumber = 0;

    if ((f = fopen(fname , "r")) == NULL) {
        sc_error("Can't read file \"%s\"", fname);
        return -1;
    }

    // Check max length of line
    int max = max_length(f) + 1;
    if (max == 0) {
        sc_error("Can't read file \"%s\"", fname);
        return -1;
    }
    char line_in[max];
    char line_in_head[max];
    char align[max];
    rewind(f);

    while ( ! feof(f) && (fgets(line_in, sizeof(line_in), f) != NULL) ) {

        // this hack is for importing file that have DOS eol
        int l = strlen(line_in);
        while (l--){
            if (line_in[l] == 0x0d) {
                line_in[l] = '\0';
                break;
            }
        }

        /*
           if ( line_in[0] == '|' && line_in[strlen(line_in)-1] == '|') {
           pipe = 1;
           }
           */
        //pipe = 0;
        del_char(line_in, 0);
        del_char(line_in, strlen(line_in)-1);

        if(r==1){
            strcpy(line_in_head, line_in);

            token = xstrtok(line_in_head, delim);
            c = 0;

            while (token != NULL && c < ABSMAXCOLS) {
                clean_carrier(token);
                token = ltrim(token, ' ');
                token = rtrim(token, ' ');

                if((token[0] == ':' && token[strlen(token)-1] == '-') ||
                        (token[0] == '-' && token[strlen(token)-1] == '-')){
                    align[c] = 'l';
                    swprintf(line_interp_align, BUFFERSIZE, L"leftjustify %s", v_name(r-1, c));

                }
                else if(token[0] == '-' && token[strlen(token)-1] == ':'){
                    align[c] = 'r';
                    swprintf(line_interp_align, BUFFERSIZE, L"rightjustify %s", v_name(r-1, c));
                }
                else{
                    swprintf(line_interp_align, BUFFERSIZE, L"center %s", v_name(r-1, c));
                    align[c] = 'c';
                }

                send_to_interp(line_interp_align);
                token = xstrtok(NULL, delim);
                c++;
            }
        }
        else{

            // Split string using the delimiter
            token = xstrtok(line_in, delim);

            c = 0;

            while( token != NULL ) {
                if(r == 0){
                    rownr = r;
                }
                else{
                    rownr = r-1;
                }

                clean_carrier(token);
                token = ltrim(token, ' ');
                token = rtrim(token, ' ');

                char * st = str_replace(token, "\"", "''"); //replace double quotes inside string

                // number import
                if (isnumeric(st) && strlen(st) && ! atoi(get_conf_value("import_delimited_to_text"))) {
                    //wide char
                    swprintf(line_interp, BUFFERSIZE, L"let %s%d=%s", coltoa(c), rownr, st);

                    // text import
                } else if (strlen(st)){
                    //wide char
                    swprintf(line_interp, BUFFERSIZE, L"label %s%d=\"%s\"", coltoa(c), rownr, st);
                }
                //wide char
                if (strlen(st) && fits_in_sheet(rownr + 1, c + 1, MAXROWS)) {
                    send_to_interp(line_interp);

                    if(r>0){
                        if(align[c] == 'l'){
                            swprintf(line_interp_align, BUFFERSIZE, L"leftjustify %s", v_name(rownr, c));
                        }
                        else if(align[c] == 'r'){
                            swprintf(line_interp_align, BUFFERSIZE, L"rightjustify %s", v_name(rownr, c));
                        }
                        else{
                            swprintf(line_interp_align, BUFFERSIZE, L"center %s", v_name(rownr, c));
                        }
                        send_to_interp(line_interp_align);
                    }

                }
                free(st);

                if (++c > cf) cf = c;
                token = xstrtok(NULL, delim);
            }
        }

        r++;
    }
    roman->cur_sh->maxrow = (r > MAXROWS ? MAXROWS : r) - 1;
    roman->cur_sh->maxcol = (cf > ABSMAXCOLS ? ABSMAXCOLS : cf) - 1;

    auto_fit(roman->cur_sh, 0, roman->cur_sh->maxcols - 1, DEFWIDTH);

    fclose(f);

    EvalAll();
    return 0;
}


/**
 * \brief Export to CSV, TAB, or plain TXT
 * \param[in] r0
 * \param[in] c0
 * \param[in] rn
 * \param[in] cn
 * \return none
 */
void do_export(int r0, int c0, int rn, int cn) {
    char * curfile = session->cur_doc->name;
    int force_rewrite = 0;
    char type_export[4] = "";
    char ruta[PATHLEN];
    char linea[BUFFERSIZE];

    if (inputline[1] == L'!') force_rewrite = 1;
    wcstombs(linea, inputline, BUFFERSIZE); // Use new variable to keep command history untouched
    del_range_chars(linea, 0, 1 + force_rewrite); // Remove 'e' or 'e!' from inputline

    // Get format to export
    if (str_in_str(linea, "csv") == 0) {
        strcpy(type_export, "csv");
    } else if (str_in_str(linea, "tab") == 0) {
        strcpy(type_export, "tab");
    } else if (str_in_str(linea, "tex") == 0) {
        strcpy(type_export, "tex");
    } else if (str_in_str(linea, "txt") == 0) {
        strcpy(type_export, "txt");
    } else if (str_in_str(linea, "mkd") == 0) {
        strcpy(type_export, "mkd");
    }

    // Get route and file name to write.
    // Use parameter if any.
    if (strlen(linea) > 4) {   // ex. 'csv '
        del_range_chars(linea, 0, 3); // remove 'csv'
        strcpy(ruta, linea);

    // Use curfile name and '.csv' o '.tab' extension
    // Remove current '.sc' extension if necessary
    } else if (curfile != NULL && curfile[0]) {
        strcpy(ruta, curfile);
        char * ext = strrchr(ruta, '.');
        if (ext != NULL) del_range_chars(ruta, strlen(ruta) - strlen(ext), strlen(ruta)-1);
        sprintf(ruta + strlen(ruta), ".%s", type_export);

    } else {
        sc_error("No filename specified !");
        return;
    }

    if (! force_rewrite && file_exists(ruta) && strlen(ruta) > 0) {
        sc_error("File %s already exists. Use \"!\" to force rewrite.", ruta);
        return;
    }

    #ifdef AUTOBACKUP
    // check if backup of fname exists.
    // if it exists and '!' is set, remove it.
    // if it exists and curfile = fname, remove it.
    // else return.
    if (( !strcmp(type_export, "csv") || !strcmp(type_export, "tab")) && (strlen(ruta) && backup_exists(ruta))) {
        if (force_rewrite || (strlen(curfile) && !strcmp(curfile, ruta))) {
            remove_backup(ruta);
        } else {
            sc_error("Backup file of %s exists. Use \"!\" to force the write process.", ruta);
            return;
        }
    }
    #endif

    // Call export routines
    if (strcmp(type_export, "csv") == 0) {
        export_delim(ruta, get_delim("csv"), r0, c0, rn, cn, 1);
    } else if (strcmp(type_export, "tab") == 0) {
        export_delim(ruta, '\t', r0, c0, rn, cn, 1);
    } else if (strcmp(type_export, "tex") == 0) {
        export_latex(ruta, r0, c0, rn, cn, 1);
    } else if (strcmp(type_export, "txt") == 0) {
        export_plain(ruta, r0, c0, rn, cn);
    } else if (strcmp(type_export, "mkd") == 0) {
        export_markdown(ruta, r0, c0, rn, cn);
    }
}


/**
 * \brief Name of the error of a cell, as it is shown in the screen
 * \return the name. NULL if the cell has no error
 */
const char * cell_error_name(struct ent * p) {
    if (p->cellerror == CELLOK) return NULL;
    // CELLINVALID is used in the cells that refer to other one that has an error. they show the same error
    return p->cellerror == CELLREF ? "REF" : "ERROR";
}


/**
 * \brief Check if the text of a cell has to be exported
 * \details As in the screen, the text is not shown together with a date
 * \return 1 if so. 0 otherwise
 */
int cell_has_text(struct ent * p) {
    if (p->label == NULL || p->label[0] == '\0') return 0;
    return ! (p->flags & is_valid && p->format && p->format[0] == 'd');
}


/**
 * \brief Join the text and the number of a cell, for the formats where each cell is just one field
 * \param[in] p
 * \param[in] num the number, already formatted. Empty if the cell has just a text
 * \param[in] trim set to remove the spaces at the beginning of the text
 * \return a new string, that has to be freed: "text", "number", or "text number"
 */
char * join_text_and_number(struct ent * p, const char * num, int trim) {
    const char * text = cell_has_text(p) ? p->label : "";
    while (trim && *text == ' ') text++;
    while (*num == ' ') num++;
    size_t size = strlen(text) + strlen(num) + 2;
    char * out = scxmalloc(size);
    snprintf(out, size, "%s%s%s", text, *text && *num ? " " : "", num);
    return out;
}


/**
 * \brief Export to md file with markdown table
 * \param[in] fname file name
 * \param[in] r0
 * \param[in] c0
 * \param[in] rn
 * \param[in] cn
 * \return 0 on success; -1 on error
 */
int export_markdown(char * fname, int r0, int c0, int rn, int cn) {
    struct roman * roman = session->cur_doc;
    FILE * f;
    int row, col;
    register struct ent ** pp;
    int pid = 0;
    wchar_t out[FBUFLEN] = L"";

    if (fname == NULL)
        f = stdout;
    else {
        sc_info("Writing file \"%s\"...", fname);
        if ((f = openfile(fname, &pid, NULL)) == (FILE *)0) {
            sc_error ("Can't create file \"%s\"", fname);
            return -1;
        }
    }

    // to prevent empty lines at the end of the file
    struct ent * ent = go_end(roman->cur_sh);
    if (rn > ent->row) rn = ent->row;
    ent = goto_last_col(roman->cur_sh); // idem with columns
    if (cn > ent->col) cn = ent->col;

    char num [FBUFLEN] = "";
    char text[FBUFLEN] = "";
    char formated_s[FBUFLEN] = "";
    int res = -1;
    int align = 1;
    int dash_num;
    int rowfmt;
    size_t dash_size = 2, dash_len = 0; // the line of the header has all the columns, no matter how many they are
    for (col = c0; col <= cn; col++) dash_size += roman->cur_sh->fwidth[col] + 3;
    char * dashline = scxmalloc(dash_size);
    dashline[0] = '\0';

    for (row = r0; row <= rn; row++) {
        for (rowfmt=0; rowfmt < roman->cur_sh->row_format[row]; rowfmt++) {

            // ignore hidden rows
            //if (row_hidden[row]) continue;

            for (pp = ATBL(roman->cur_sh, roman->cur_sh->tbl, row, col = c0); col <= cn; col++, pp++) {
                // ignore hidden cols
                //if (col_hidden[col]) continue;

                if (col == c0) {
                    (void) fprintf (f, "| ");
                } else if (col <= cn) {
                    (void) fprintf (f, " | ");
                }


                if (*pp) {
                    num [0] = '\0';
                    text[0] = '\0';
                    out [0] = L'\0';
                    formated_s[0] = '\0';
                    res = -1;
                    align = 1;

                    // If a numeric value exists
                    if (cell_error_name(*pp) != NULL) {
                        strcpy(num, cell_error_name(*pp));
                    } else if ( (*pp)->flags & is_valid) {
                        res = ui_get_formated_value(pp, col, formated_s);
                        // res = 0, indicates that in num we store a date
                        // res = 1, indicates a format is applied in num
                        if (res == 0 || res == 1) {
                            strcpy(num, formated_s);
                        } else if (res == -1) {
                            sprintf(num, "%.*f", roman->cur_sh->precision[col], (*pp)->v);
                        }
                    }

                    // If a string exists
                    if (cell_error_name(*pp) == NULL && cell_has_text(*pp)) {
                        char * s = join_text_and_number(*pp, num, 1);
                        str_copy_cut(text, s, sizeof(text));
                        scxfree(s);
                        align = 1;                                // right alignment
                        if (num[0] != '\0') {                     // number and text
                            num[0] = '\0';
                        } else if ((*pp)->flags & is_label) {     // center alignment
                            align = 0;
                        } else if ((*pp)->flags & is_leftflush) { // left alignment
                            align = -1;
                        }
                    }

                    // a text that does not fit in the column is exported anyway, since columns do not need to be aligned
                    wchar_t wtext[FBUFLEN] = L"";
                    if ((mbstowcs(wtext, text, FBUFLEN - 1) != (size_t) -1 && roman->cur_sh->row_format[row] == 1 &&
                        wcswidth(wtext, wcslen(wtext)) > roman->cur_sh->fwidth[col]) ||
                        count_text_lines(text) > roman->cur_sh->row_format[row]) {
                        fprintf (f, "%s", text);
                    } else {
                        pad_and_align (text, num, roman->cur_sh->fwidth[col], align, 0, out, roman->cur_sh->row_format[row]);

                        wchar_t new[wcslen(out) + roman->cur_sh->fwidth[col] + 1]; // it is filled with spaces
                        wcscpy(new, out);
                        int cw = count_width_widestring(new, roman->cur_sh->fwidth[col]);

                        if (wcslen(new) > cw && rowfmt) {
                            int count_row = 0;
                            for (count_row = 0; count_row < rowfmt; count_row++) {
                                cw = count_width_widestring(new, roman->cur_sh->fwidth[col]);
                                if (cw) del_range_wchars(new, 0, cw-1);
                                int whites = roman->cur_sh->fwidth[col] - wcswidth(new, wcslen(new));
                                while (whites-- > 0) add_wchar(new, L' ', wcslen(new));
                            }
                            new[cw] = L'\0';
                            fprintf (f, "%ls", new);
                        } else if (! rowfmt && wcslen(new)) {
                            if (get_conf_int("truncate") || !get_conf_int("overlap")) new[cw] = L'\0';
                            fprintf (f, "%ls", new);
                        } else {
                            fprintf (f, "%*s", roman->cur_sh->fwidth[col], " ");
                        }
                    }
                } else {
                    fprintf (f, "%*s", roman->cur_sh->fwidth[col], " ");
                }

                // Make header border of dashes with alignment characters
                // Column alignment is bases on cell alignments of first row
                if (row == r0 && ! rowfmt) {
                    if (col == c0) dashline[dash_len++] = '|';
                    dashline[dash_len++] = align <= 0 ? ':' : '-';
                    for (dash_num = 0; dash_num < roman->cur_sh->fwidth[col]; dash_num++) dashline[dash_len++] = '-';
                    dashline[dash_len++] = align >= 0 ? ':' : '-';
                    dashline[dash_len++] = '|';
                    dashline[dash_len] = '\0';
                }

            }
            fprintf(f," |\n");
        }

        if (row == r0) (void) fprintf(f,"%s\n",dashline);
    }
    scxfree(dashline);

    if (fname != NULL) {
        if (closefile(f, pid, 0) != 0) {
            sc_error("File \"%s\" could not be saved", fname);
            return -1;
        }
        if (! pid) {
            sc_info("File \"%s\" written", fname);
        }
    }
    return 0;
}


/**
 * \brief Export to plain TXT
 * \param[in] fname file name
 * \param[in] r0
 * \param[in] c0
 * \param[in] rn
 * \param[in] cn
 * \return none
 */
void export_plain(char * fname, int r0, int c0, int rn, int cn) {
    struct roman * roman = session->cur_doc;
    FILE * f;
    int row, col;
    register struct ent ** pp;
    int pid;
    wchar_t out[FBUFLEN] = L"";

    if (fname == NULL)
        f = stdout;
    else {
        sc_info("Writing file \"%s\"...", fname);
        if ((f = openfile(fname, &pid, NULL)) == (FILE *)0) {
            sc_error ("Can't create file \"%s\"", fname);
            return;
        }
    }

    // to prevent empty lines at the end of the file
    struct ent * ent = go_end(roman->cur_sh);
    if (rn > ent->row) rn = ent->row;
    ent = goto_last_col(roman->cur_sh); // idem with columns
    if (cn > ent->col) cn = ent->col;

    char num [FBUFLEN] = "";
    char text[FBUFLEN] = "";
    char formated_s[FBUFLEN] = "";
    int res = -1;
    int align = 1;
    int rowfmt;

    for (row = r0; row <= rn; row++) {
        for (rowfmt = 0; rowfmt < roman->cur_sh->row_format[row]; rowfmt++) {

            // ignore hidden rows
            //if (row_hidden[row]) continue;

            for (pp = ATBL(roman->cur_sh, roman->cur_sh->tbl, row, col = c0); col <= cn; col++, pp++) {
                // ignore hidden cols
                //if (col_hidden[col]) continue;

                if (*pp) {

                    num [0] = '\0';
                    text[0] = '\0';
                    out [0] = L'\0';
                    formated_s[0] = '\0';
                    res = -1;
                    align = 1;

                    // If a numeric value exists
                    if (cell_error_name(*pp) != NULL) {
                        strcpy(num, cell_error_name(*pp));
                    } else if ( (*pp)->flags & is_valid) {
                        res = ui_get_formated_value(pp, col, formated_s);
                        // res = 0, indicates that in num we store a date
                        // res = 1, indicates a format is applied in num
                        if (res == 0 || res == 1) {
                            strcpy(num, formated_s);
                        } else if (res == -1) {
                            sprintf(num, "%.*f", roman->cur_sh->precision[col], (*pp)->v);
                        }
                    }

                    // If a string exists
                    if ((*pp)->label && cell_error_name(*pp) == NULL) {
                        str_copy_cut(text, (*pp)->label, sizeof(text));
                        align = 1;                                // right alignment
                        if ((*pp)->flags & is_label) {            // center alignment
                            align = 0;
                        } else if ((*pp)->flags & is_leftflush) { // left alignment
                            align = -1;
                        } else if (res == 0) {                    // res must ¿NOT? be zero for label to be printed
                            text[0] = '\0';
                        }
                    }

                    // as in the screen, the text is not shown together with a date
                    if ((*pp)->flags & is_valid && (*pp)->format && (*pp)->format[0] == 'd') text[0] = '\0';

                    pad_and_align (text, num, roman->cur_sh->fwidth[col], align, 0, out, roman->cur_sh->row_format[row]);

                    wchar_t new[wcslen(out) + roman->cur_sh->fwidth[col] + 1]; // it is filled with spaces
                    wcscpy(new, out);
                    int cw = count_width_widestring(new, roman->cur_sh->fwidth[col]);

                    if (wcslen(new) > cw && rowfmt) {
                        int count_row = 0;
                        for (count_row = 0; count_row < rowfmt; count_row++) {
                            cw = count_width_widestring(new, roman->cur_sh->fwidth[col]);
                            if (cw) del_range_wchars(new, 0, cw-1);
                            int whites = roman->cur_sh->fwidth[col] - wcswidth(new, wcslen(new));
                            while (whites-- > 0) add_wchar(new, L' ', wcslen(new));
                        }
                        new[cw] = L'\0';
                        fprintf (f, "%ls", new);
                    } else if (! rowfmt && wcslen(new)) {
                        if (get_conf_int("truncate") || !get_conf_int("overlap")) new[cw] = L'\0';
                        fprintf (f, "%ls", new);
                    } else {
                        fprintf (f, "%*s", roman->cur_sh->fwidth[col], " ");
                    }
                } else {
                    fprintf (f, "%*s", roman->cur_sh->fwidth[col], " ");
                }
            }
            fprintf(f,"\n");
        }
    }
    if (fname != NULL) {
        closefile(f, pid, 0);
        if (! pid) {
            sc_info("File \"%s\" written", fname);
        }
    }

}


/**
 * \brief Export current tbl to latex format
 * \param[in] fname file name
 * \param[in] r0
 * \param[in] c0
 * \param[in] rn
 * \param[in] cn
 * \return none
 */
void export_latex(char * fname, int r0, int c0, int rn, int cn, int verbose) {
    struct roman * roman = session->cur_doc;
    FILE * f;
    int row, col;
    register struct ent ** pp;
    int pid;

    // to prevent empty lines at the end of the file
    struct ent * ent = go_end(roman->cur_sh);
    if (rn > ent->row) rn = ent->row;
    ent = goto_last_col(roman->cur_sh); // idem with columns
    if (cn > ent->col) cn = ent->col;

    if (verbose) sc_info("Writing file \"%s\"...", fname);

    if (fname == NULL)
        f = stdout;
    else {
        if ((f = openfile(fname, &pid, NULL)) == (FILE *)0) {
            if (verbose) sc_error ("Can't create file \"%s\"", fname);
            return;
        }
    }

    // do the stuff
    fprintf(f,"%% ** sc-im spreadsheet output\n\\begin{tabular}{");
    for (col=c0;col<=cn; col++) fprintf(f,"c");
    fprintf(f, "}\n");
    char coldelim = '&';
    for (row=r0; row<=rn; row++) {
        for (pp = ATBL(roman->cur_sh, roman->cur_sh->tbl, row, col=c0); col<=cn; col++, pp++) {
            if (*pp) {
                char field[FBUFLEN] = "";
                const char * error = cell_error_name(*pp);
                if (error == NULL && (*pp)->flags & is_valid) {
                    if ((*pp)->format) {
                        if (*((*pp)->format) == 'd') {
                            format_date(field, sizeof(field), ((*pp)->format)+1, (*pp)->v);
                        } else
                            format((*pp)->format, roman->cur_sh->precision[col], (*pp)->v, field, sizeof(field));
                    } else {
                        (void) engformat(roman->cur_sh->realfmt[col], roman->cur_sh->fwidth[col], roman->cur_sh->precision[col], (*pp) -> v, field, sizeof(field));
                    }
                }
                if (error != NULL) {
                    (void) fprintf (f, "%s", error);
                } else if (cell_has_text(*pp)) {
                    char * s = join_text_and_number(*pp, field, 1);
                    unspecial(f, s, coldelim);
                    scxfree(s);
                } else {
                    unspecial(f, field, coldelim);
                }
            }
                if (col < cn) fprintf(f,"%c", coldelim);
        }
        if (row < rn) (void) fprintf (f, "\\\\");
        fprintf(f,"\n");
    }

    fprintf(f,"\\end{tabular}\n%% ** end of sc-im spreadsheet output\n");

    if (fname != NULL) closefile(f, pid, 0);

    if (! pid && verbose) sc_info("File \"%s\" written", fname);
}


/**
 * \brief unspecial()
 *
 * \details Add a backslash to the chars that are special in a table
 *
 * \param[in] f file pointer
 * \param[in] srt string pointer
 * \param[in] delim
 *
 * \return none
 */
void unspecial(FILE * f, char * str, int delim) {
    if (*str == '\\') str++; // delete wheeling string operator, OK?
    while (*str) {
        // for LATEX export
        if (delim == '&' && ( (*str == '&') || (*str == '$') ||
           (*str == '#') || (*str == '%') || (*str == '{') || (*str == '}') || (*str == '&')))
           putc('\\', f);
        putc(*str, f);
        str++;
    }
}


/**
 * \brief Write a field of a csv or tab file
 * \details If it has delimiters or double quotes, it is written between double quotes, and each quote
 * of the text is written twice. See next_csv_field()
 * \param[in] f
 * \param[in] str
 * \param[in] delim
 * \return none
 */
static void write_csv_field(FILE * f, const char * str, char delim) {
    // a text like "\-" fills the cell with that character
    if (str[0] == '\\' && str[1] != '\0' && str[2] == '\0') str++;

    int quoted = strchr(str, ',') != NULL || strchr(str, delim) != NULL || strchr(str, '"') != NULL;
    if (quoted) putc('"', f);
    for (; *str != '\0'; str++) {
        if (*str == '"') putc('"', f);
        putc(*str, f);
    }
    if (quoted) putc('"', f);
}


/**
 * \brief export_delim() - export current tbl to delimited format
 * \param[in] fname full path of the file
 * \param[in] coldelim
 * \param[in] r0
 * \param[in] c0
 * \param[in] rn
 * \param[in] cn
 * \param[in] verbose
 * \return 0 on success; -1 on error
 */
int export_delim(char * fname, char coldelim, int r0, int c0, int rn, int cn, int verbose) {
    struct roman * roman = session->cur_doc;
    struct sheet * sh = roman->cur_sh;
    FILE * f;
    int row, col;
    struct ent ** pp;
    int pid = 0;

    // to prevent empty lines at the end of the file
    struct ent * ent = go_end(sh);
    if (rn > ent->row) rn = ent->row;
    ent = goto_last_col(sh); // idem with columns
    if (cn > ent->col) cn = ent->col;

    if (verbose) sc_info("Writing file \"%s\"...", fname);

    if (fname == NULL)
        f = stdout;
    else {
        if ((f = openfile(fname, &pid, NULL)) == (FILE *)0) {
            if (verbose) sc_error ("Can't create file \"%s\"", fname);
            return -1;
        }
    }

    for (row = r0; row <= rn; row++) {
        for (pp = ATBL(sh, sh->tbl, row, col = c0); col <= cn; col++, pp++) {
            int last_valid_col = right_limit(sh, row)->col; // for issue #374
            if (col > last_valid_col) continue;
            if (*pp) {
                char field[FBUFLEN] = "";
                const char * error = cell_error_name(*pp);
                if (error == NULL && (*pp)->flags & is_valid) {
                    if ((*pp)->format) {
                        if (*((*pp)->format) == 'd') {  // Date format
                            format_date(field, sizeof(field), ((*pp)->format)+1, (*pp)->v);
                        } else {                        // Numeric format
                            format((*pp)->format, sh->precision[col], (*pp)->v, field, sizeof(field));
                        }
                    } else { //eng number format
                        (void) engformat(sh->realfmt[col], sh->fwidth[col], sh->precision[col], (*pp)->v, field, sizeof(field));
                    }
                }
                if (error != NULL) {
                    (void) fprintf (f, "%s", error);
                } else {
                    char * s = join_text_and_number(*pp, field, 0);
                    write_csv_field(f, s, coldelim);
                    scxfree(s);
                }
            }
            if (col < cn && col < last_valid_col)
                (void) fprintf(f,"%c", coldelim);
        }
        (void) fprintf(f,"\n");
    }
    if (fname != NULL && closefile(f, pid, 0) != 0) {
        if (verbose) sc_error("File \"%s\" could not be saved", fname);
        return -1;
    }

    if (! pid && verbose) {
        sc_info("File \"%s\" written", fname);
    }
    return 0;
}


/**
 * \brief Check what is the max length of all the lines in a file
 * \details Check the maximum length of lines in a file. Note:
 * FILE * f shall be opened.
 * \param[in] f file pointer
 * \return file length + 1
 */
int max_length(FILE * f) {
    if (f == NULL) return -1;
    int count = 0, max = 0;
    int c = fgetc(f);

    while (c != EOF) {
        if (c != '\n') {
            count++;
        } else if (count > max) {
            max = count;
            count = 0;
        } else {
            count = 0;
        }
        c = fgetc(f);
    }
    if (count > max) max = count; // last line may not end with a newline
    return max + 1;
}


/**
 * \brief Check the number of lines of a file
 * \details Check the numbers of lines of a file. it count \n chars.
 * FILE * f shall be opened.
 * \param[in] f file pointer
 * \return number
 */
int count_lines(FILE * f) {
    int count = 0;
    if (f == NULL) return count;
    int c = fgetc(f);

    while (c != EOF) {
        if (c == '\n') count++;
        c = fgetc(f);
    }
    return count;
}


/**
 * \brief Look for a Lua script, a C module or a plot template
 * \details They are looked for in the directories of the configuration and in the one where sc-im is installed.
 * The current directory is not one of them: it could have files that came with a sheet of other person
 * \param[in] name relative to those directories
 * \param[in] len length of name
 * \param[out] path of PATHLEN bytes
 * \return 1 if it exists. 0 otherwise
 */
int plugin_exists(char * name, int len, char * path) {
    char * home = getenv("HOME");
    char * xdg = getenv("XDG_CONFIG_HOME");
    // a sheet can have the name: it can not go to other directory
    if (! strncmp(name, "../", 3) || strstr(name, "/../") != NULL) return 0;

    struct { const char * dir; const char * subdir; } places[] = {
        { xdg, "/sc-im" },
        { home, "/" CONFIG_DIR }, // default ~/.config/sc-im
        { home, "/.scim" },       // legacy path
        { HELP_PATH, "" }
    };
    int i;
    for (i = 0; i < 4; i++) {
        if (places[i].dir == NULL) continue;
        int n = snprintf(path, PATHLEN, "%s%s/%.*s", places[i].dir, places[i].subdir, len, name);
        if (n < 0 || n >= PATHLEN) continue;
        FILE * fp = fopen(path, "r");
        if (fp != NULL) {
            fclose(fp);
            return 1;
        }
    }
    return 0;
}


void * do_autobackup(void *arg) {
    struct sheet  * sh = session->cur_doc->cur_sh;
    char * curfile = session->cur_doc->name;
    int len;
    if (curfile == NULL || ! (len = strlen(curfile))) return (void *) -1;
    //if (session->cur_doc->loading || ! len) return (void *) -1;
    //if (! len || ! session->cur_doc->modflg) return (void *) -1;

    char * pstr = strrchr(curfile, '/');
    int pos = pstr == NULL ? -1 : pstr - curfile;
    char name[PATHLEN] = {'\0'};
    char namenew[PATHLEN] = {'\0'};
    strcpy(name, curfile);
    add_char(name, '.', pos+1);
    sprintf(name + strlen(name), ".bak");
    sprintf(namenew, "%.*s.new", PATHLEN-5, name);
    //if (get_conf_int("debug")) sc_info("doing autobackup of file:%s", name);

    // create new version
    if (! strcmp(&name[strlen(name)-7], ".sc.bak")) {
        register FILE * f;
        if ((f = fopen(namenew , "w")) == NULL) return (void *) -1;
        write_fd(f, session->cur_doc);
        fclose(f);
    } else if (! strcmp(&name[strlen(name)-8], ".csv.bak")) {
        export_delim(namenew, get_delim("csv"), 0, 0, sh->maxrow, sh->maxcol, 0);
#ifdef XLSX_EXPORT
    } else if (! strcmp(&name[strlen(name)-9], ".xlsx.bak")) {
        export_delim(namenew, ',', 0, 0, sh->maxrow, sh->maxcol, 0);
        export_xlsx(namenew);
#endif
    } else if (! strcmp(&name[strlen(name)-8], ".tab.bak") || ! strcmp(&name[strlen(name)-8], ".tsv.bak")) {
        export_delim(namenew, '\t', 0, 0, sh->maxrow, sh->maxcol, 0);
    }

    // delete if exists name
    remove(name);

    // rename name.new to name
    rename(namenew, name);

    return (void *) 0;
}


/**
 * \brief Check if it is time to do an autobackup
 * \return none
 */
void handle_backup() {
    #ifdef AUTOBACKUP
    extern struct timeval lastbackup_tv; // last backup timer
    extern struct timeval current_tv; //runtime timer

    int autobackup = get_conf_int("autobackup");
    if (autobackup && autobackup > 0 && (current_tv.tv_sec - lastbackup_tv.tv_sec > autobackup || (lastbackup_tv.tv_sec == 0 && lastbackup_tv.tv_usec == 0))) {
        #ifdef HAVE_PTHREAD
            if (pthread_exists) pthread_join (fthread, NULL);
            pthread_exists = (pthread_create(&fthread, NULL, do_autobackup, NULL) == 0) ? 1 : 0;
        #else
            do_autobackup();
        #endif
        gettimeofday(&lastbackup_tv, NULL);
    }
    #endif
    return;
}


/**
 * \brief Remove autobackup file
 * \details Remove autobackup file. Used when quitting or when loading
 * a new file.
 * \param[in] file file pointer
 * \return none
 */
void remove_backup(char * file) {
    int len = strlen(file);
    if (!len) return;
    char * pstr = strrchr(file, '/');
    int pos = pstr == NULL ? -1 : pstr - file;
    char name[len+6];
    strcpy(name, file);
    add_char(name, '.', pos+1);
    sprintf(name + strlen(name), ".bak");
    remove(name);
    return;
}


/**
 * \brief TODO Document backup_exists()
 * \param[in] file file pointer
 * \return none
 */
int backup_exists(char * file) {
    int len = strlen(file);
    if (!len) return 0;
    char * pstr = strrchr(file, '/');
    int pos = pstr == NULL ? -1 : pstr - file;
    char name[len+6];
    strcpy(name, file);
    add_char(name, '.', pos+1);
    sprintf(name + strlen(name), ".bak");
    FILE * fp;
    if ((fp = fopen((char *) name, "r"))) {
        fclose(fp);
        return 1;
    }
    return 0;
}


/**
 * \brief open file nested
 * \param[in] file name string
 * \return none
 */
void openfile_nested(char * file) {
    char * cmd = get_conf_value("default_open_file_under_cursor_cmd");
    char * home = getenv("HOME");
    if (cmd == NULL || ! strlen(cmd)) return;

    // the text of the cell is just one argument. the shell must not run anything of it. it does not expand ~ either
    char * path = scxmalloc(strlen(file) + (home ? strlen(home) : 0) + 1);
    if (home != NULL && ! strncmp(file, "~/", 2)) sprintf(path, "%s%s", home, file + 1);
    else strcpy(path, file);
    file = path;

    char * syscmd = scxmalloc(strlen(cmd) + 4 * strlen(file) + 4);
    char * s = syscmd + sprintf(syscmd, "%s '", cmd);
    for (; *file != '\0'; file++) {
        if (*file == '\'') {
            strcpy(s, "'\\''");
            s += 4;
        } else
            *s++ = *file;
    }
    strcpy(s, "'");
    system(syscmd);
    scxfree(syscmd);
    scxfree(path);
}


/**
 * \brief Keep a line with a color of the sheet that is being read, to write it when it is saved
 * \details Colors are the same for the whole program, and they are not used without the interface.
 * So the line is kept as it was written. The ones of scimrc, or of the user, are not kept.
 * \return none
 */
void keep_color_line() {
    struct roman * roman = session->cur_doc;
    if (! sheet_line) return;
    roman->colors = realloc(roman->colors, (roman->n_colors + 1) * sizeof(char *));
    roman->colors[roman->n_colors++] = strndup(line, strcspn(line, "\r\n"));
}


/**
 * \brief open file under cursor
 * \param[in] current row and column
 * \return none
 */
void openfile_under_cursor(int r, int c) {
    struct roman * roman = session->cur_doc;
    register struct ent ** pp;
    pp = ATBL(roman->cur_sh, roman->cur_sh->tbl, r, c);
    if (*pp && (*pp)->label) {
        char text[FBUFLEN] = "";
        str_copy_cut(text, (*pp)->label, sizeof(text));
        openfile_nested(text);
    }
}


/*
 * function that takes argv arguments and create a new
 * roman struct for each file and attach it to main session
 * DISABLED BY DESIGN
void readfile_argv(int argc, char ** argv) {
    for (int i = 1; i < argc; i++) {
        if (strncmp(argv[i], "--", 2) ) { // a file was passed as argv. try to handle it
            printf("%s\n", argv[i]);

            struct roman * roman = calloc(1, sizeof(struct roman));
            roman->name = argv[i];
            roman->first_sh = NULL;
            roman->cur_sh = NULL;

            // save roman inside session
            INSERT(roman, (session->first_doc), (session->last_doc), next, prev);
            session->cur_doc = roman; // important: set cur_doc!

            // malloc a sheet
            roman->cur_sh = roman->first_sh = new_sheet(roman, "Sheet1");

            // grow sheet tbl
            growtbl(roman->first_sh, GROWNEW, 0, 0);

            load_sc(argv[i]);
        }
    }
    return;
}
*/


/*
 * \brief load a file into a roman struct
 * the file may contain multiple sheets
 * \return none
 */
void load_file(char * file) {
    if (file == NULL || file[0] == '\0') return;
    // Do not calloc a new roman struct everytime. See 783 PR discussion.
    // use the one allocated when loading rc file.
    struct roman * roman = session->cur_doc;
    if (roman == NULL) {
        roman = calloc(1, sizeof(struct roman));
        // save roman inside session
        INSERT(roman, (session->first_doc), (session->last_doc), next, prev);
        session->cur_doc = roman; // important: set cur_doc!
    }
    // prevent memory leak 16/02/24
    if (roman->cur_sh != NULL) {
        delete_sheet(roman, roman->cur_sh, 0);
    }

    roman->name = ! strlen(file) ? NULL : strdup(file);
    roman->first_sh = NULL;
    roman->cur_sh = NULL;

    // malloc a clean sheet
    // to make old sc file loading backwards compatible, mark it as is_allocated
    roman->cur_sh = roman->first_sh = new_sheet(roman, "Sheet1");
    roman->cur_sh->flags |= is_allocated;

    // grow sheet tbl
    growtbl(roman->first_sh, GROWNEW, 0, 0);

    // load_tbl may open an sc file or a new sc-im file that can handle sheets.
    // new_sheet() would reuse Sheet1 if loading sc-im file.
    load_tbl(file);

    // now mark 'Sheet1' as empty, removing is_allocated mark.
    roman->first_sh->flags &= ~is_allocated;
    roman->first_sh->flags |= is_empty;
    return;
}


/**
 * \brief Attempt to load a tbl into a sheet
 * \return none
 */


void load_tbl(char * loading_file) {
    char name[PATHLEN];
    strcpy(name, ""); //force name to be empty
    #ifdef NO_WORDEXP
    size_t len;
    #else
    int c;
    wordexp_t p;
    #endif

    #ifdef NO_WORDEXP
    if ((len = strlen(loading_file)) >= sizeof(name)) {
        sc_info("File path too long: '%s'", loading_file);
        return;
    }
    memcpy(name, loading_file, len+1);
    #else
    int rc;
    if((rc = wordexp(loading_file, &p, WRDE_NOCMD))== 0){
        for (c=0; c < p.we_wordc; c++) {
            if (c) sprintf(name + strlen(name), " ");
            sprintf(name + strlen(name), "%s", p.we_wordv[c]);
        }
        wordfree(&p);
    } else{
        sc_error("%s", worderror(rc));
        return;
    }

    #endif

    // a name that begins with | would be taken as a command when saving the file
    if (name[strspn(name, " ")] == '|') {
        size_t length = strlen(name);
        if (length + 3 > sizeof(name)) {
            sc_error("File path too long");
            return;
        }
        memmove(name + 2, name, length + 1);
        memcpy(name, "./", 2);
    }

    if (strlen(name) != 0) {
        sc_readfile_result result = readfile(name, 0);

        // the file could not be opened: forget its name. if not, :w or :wq would overwrite it (issue 625)
        struct roman * roman = session->cur_doc;
        if (result == SC_READFILE_ERROR && roman->name != NULL) {
            free(roman->name);
            roman->name = NULL;
        }

        if (! get_conf_int("nocurses")) {
            if (result == SC_READFILE_DOESNTEXIST) {
                // It's a new record!
                sc_info("New file: \"%s\"", name);
            } else if (result == SC_READFILE_ERROR) {
                sc_info("\"%s\" is not a sc-im compatible file", name);
            }
        }
    }
}

const char *worderror(int errnum) {
    switch (errnum)
    {
    #ifndef NO_WORDEXP
    case WRDE_BADCHAR:
        return "File name with <newline>, '|', '&', ';', '<', '>', '(', ')', '{', '}' not supported";
    case WRDE_BADVAL:
        return "Reference to undefined shell variable when WRDE_UNDEF was set in flags to wordexp()";
    case WRDE_CMDSUB:
        return "Command substitution requested when WRDE_NOCMD was set in flags to wordexp()";
    case WRDE_NOSPACE:
        return "Attempt to allocate memory in wordexp() failed";
    case WRDE_SYNTAX:
        return "Shell syntax error, such as unbalanced parentheses or unterminated string";
    #endif
    default:
        return "Unknown error from wordexp() function";
    }
}

/**
 * \brief create an empty workbook and attach it to session
 * \return [int] -> return -1 (and quit app) if cannot alloc - return 0 on success
 */
int create_empty_wb() {
        struct roman * roman = calloc(1, sizeof(struct roman));
        roman->name = NULL;
        roman->first_sh = NULL;
        roman->cur_sh = NULL;

        // save roman inside session
        INSERT(roman, (session->first_doc), (session->last_doc), next, prev);
        session->cur_doc = roman; // important: set cur_doc!

        // malloc a sheet
        roman->cur_sh = roman->first_sh = new_sheet(roman, "Sheet1");

        // grow sheet tbl
        if (! growtbl(roman->first_sh, GROWNEW, 0, 0)) {
            exit_app(-1);
            return -1;
        }

        erasedb(roman->first_sh, 0);

        // mark 'Sheet1' as empty, removing is_allocated mark.
        roman->first_sh->flags |= is_empty;
        return 0;
}
