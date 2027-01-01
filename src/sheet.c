/*******************************************************************************
 * Copyright (c) 2013-2025, Andrés G. Martinelli <andmarti@gmail.com>          *
 * All rights reserved.                                                        *
 *                                                                             *
 * This file is a part of sc-im                                                *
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
 * \file sheet.c
 * \author Andrés G. Martinelli <andmarti@gmail.com>
 * some of this code is by Roman Pollak - @roman65536
 * \date 2021-05-20
 * \brief source file to handle sheets
 * \see Homepage: https://github.com/andmarti1424/sc-im
 */

#include <stdlib.h>
#include <ctype.h>
#include <string.h>
#include "sheet.h"
#include "file.h"
#include "yank.h"
#include "marks.h"
#include "graph.h"
#include "interp.h"
#include "cmds/cmds.h"
#include "macros.h"
#include "conf.h"
#include "tui.h"

extern struct session * session;
#ifdef UNDO
#include "undo.h"
#endif

int id_sheet = 0;

/**
 * \brief new_sheet()
 * \param[doc] roman struct
 * \param[name] sheet name
 * \return sutrct sheet *
 */
struct sheet * new_sheet(struct roman * doc, char * name) {
      struct sheet * sh;
      if ((sh = search_sheet(doc, name)) != 0 ) return sh;

      sh = (struct sheet *) calloc(1, sizeof(struct sheet));
      INSERT(sh, (doc->first_sh), (doc->last_sh), next, prev);
      sh->name = strdup(name);

      sh->tbl = NULL;

      sh->currow = 0;     /* current row of the selected cell. */
      sh->curcol = 0;     /* current column of the selected cell. */
      sh->lastrow = 0;    /* row of last selected cell */
      sh->lastcol = 0;    /* col of last selected cell */

      sh->offscr_sc_cols = 0; // off screen spreadsheet rows and columns
      sh->offscr_sc_rows = 0;
      sh->nb_frozen_rows = 0;
      sh->nb_frozen_cols = 0; // total number of frozen rows/cols
      sh->nb_frozen_screenrows = 0; // screen rows occupied by those frozen rows
      sh->nb_frozen_screencols = 0; // screen cols occupied by those frozen columns

      sh->maxcol = 0;
      sh->maxrow = 0;
      sh->id = id_sheet++; /* an id of sheet must be kept so that we can insert vertex's ordered
                              (and look them up) in the dependency graph. */
      /*
      sh->hash= (void *) calloc(HASH_NR,sizeof(void *));
      sh->nr_hash=HASH_NR;
      sh->ccol = 16;
      sh->crow = 32768;
      objs_cache_init(&sh->cache_ent, sizeof(struct Ent), NULL);
      */
      return sh;
  }

/**
 * \brief search_sheet()
 * \param[doc] roman struct
 * \param[name] sheet name
 * \return struct sheet *
 */
struct sheet * search_sheet(struct roman * doc, char * name) {
      if (doc == NULL || name == NULL || ! strlen(name)) return NULL;
      struct sheet * sh;

      for(sh = doc->first_sh; sh != 0; sh = sh->next) {
          if (sh->name == NULL) continue;
          if (! strcmp(name, sh->name)) return sh;
      }
      return NULL;
}


/**
 * \brief Look for a reference to a sheet that does not exist, as {"Name"}!A0
 * \details It is done before a command is read. If not, the reference would be to the current sheet
 * \param[in] doc
 * \param[in] command what is inside of a text is not considered
 * \param[out] name where its name begins. It ends with a double quote
 * \return length of its name. 0 if there is none
 */
int find_missing_sheet(struct roman * doc, const char * command, const char ** name) {
    const char * s = command, * end;
    while (*s != '\0') {
        if (*s == '"') { // a text. its quotes have a backslash before
            for (s++; *s != '\0' && *s != '"'; s++)
                if (*s == '\\' && s[1] != '\0') s++;
            if (*s != '\0') s++;
            continue;
        }
        if (*s++ != '{') continue;
        s += strspn(s, " ");
        if (*s != '"' || (end = strchr(s + 1, '"')) == NULL) continue;
        const char * after = end + 1 + strspn(end + 1, " ");
        if (*after != '}') continue;
        after += 1 + strspn(after + 1, " ");
        if (*after != '!') continue;

        int len = end - s - 1;
        struct sheet * sh;
        for (sh = doc->first_sh; sh != NULL; sh = sh->next)
            if (sh->name != NULL && strlen(sh->name) == len && ! strncmp(sh->name, s + 1, len)) break;
        if (sh == NULL && len) {
            *name = s + 1;
            return len;
        }
        s = after;
    }
    return 0;
}


/**
 * \brief Show a message if a command has a reference to a sheet that does not exist
 * \param[in] command
 * \return 1 if it has one, and the command has to be ignored. 0 if not
 */
int refers_to_missing_sheet(const char * command) {
    const char * name;
    int len = find_missing_sheet(session->cur_doc, command, &name);
    if (len) { // the name of the command is shown as in a file: in lowercase
        char word[32] = "";
        size_t i;
        for (i = 0; i < sizeof(word) - 1 && isalpha((unsigned char) command[i]); i++) word[i] = tolower((unsigned char) command[i]);
        command += i;
        sc_error("Sheet \"%.*s\" does not exist: %s%.*s", len, name, word, (int) strcspn(command, "\n"), command);
    }
    return len > 0;
}


/**
 * \brief get_num_sheets()
 * \param[doc] roman struct
 * \return [int] number of sheets
 */
int get_num_sheets(struct roman * doc) {
      if (doc == NULL) return 0;
      struct sheet * sh;
      int cnt = 0;
      for(sh = doc->first_sh; sh != NULL ; sh = sh->next) {
          cnt++;
      }
      return cnt;
}

/**
 * \brief free_session(): free memory of a session calling delete_doc
 * \param[doc] roman struct
 * \return void
 */
void free_session(struct session * session) {
    while (session != NULL) {
        struct roman * r_aux, * r = session->first_doc;
        // traverse romans
        while (r != NULL) {
            r_aux = r->next;
            delete_doc(session, r);
            r = r_aux;
        }
        // free session
        free(session);
        session = NULL;
    }
    return;
}


/**
 * \brief delete_doc()
 * \details delete content of a doc and free its memory calling delete_sheet()
 * \param[doc] struct roman *
 * \param[sh] struct sheet *
 * \return void
 */
void delete_doc(struct session * session, struct roman * doc) {
    // remove the link of doc to session
    REMOVE(doc, (session->first_doc), (session->last_doc), next, prev);

    // traverse doc sheets
    struct sheet * s_aux, * sh = doc->first_sh;
    while (sh != NULL) {
        s_aux = sh->next;
        delete_sheet(doc, sh, 1);
        sh = s_aux;
    }
    if (doc->name != NULL) {
        free(doc->name);
        doc->name = NULL;
    }
    while (doc->n_colors > 0) free(doc->colors[--doc->n_colors]);
    free(doc->colors);
    free(doc->incomplete);
    free(doc);
    return;
}

/**
 * \brief Count the cells of other sheets with formulas that refer to a sheet
 * \param[in] roman
 * \param[in] sh
 * \param[out] first_sh sheet of the first one of those cells
 * \param[out] first first one of those cells
 * \return number of cells
 */
static int count_sheet_refs(struct roman * roman, struct sheet * sh, struct sheet ** first_sh, struct ent ** first) {
    int count = 0;
    struct sheet * other;
    for (other = roman->first_sh; other != NULL; other = other->next) {
        if (other == sh) continue;
        int r, c;
        for (r = 0; r <= other->maxrow; r++)
            for (c = 0; c <= other->maxcol; c++) {
                struct ent * p = *ATBL(other, other->tbl, r, c);
                if (p == NULL || ! refers_to_sheet(p->expr, sh)) continue;
                if (count++ == 0) {
                    *first_sh = other;
                    *first = p;
                }
            }
    }
    return count;
}


/**
 * \brief delsheet command
 * \details If there are formulas in other sheets that refer to the sheet,
 * it is deleted only when force is set, since that cannot be undone.
 * \param[in] roman
 * \param[in] name of the sheet to delete. NULL for the current one
 * \param[in] force
 * \return none
 */
void delsheet(struct roman * roman, char * name, int force) {
    struct sheet * sh = name == NULL ? roman->cur_sh : search_sheet(roman, name);
    struct sheet * first_sh = NULL;
    struct ent * first = NULL;
    int count;

    if (sh == NULL) {
        sc_info("No sheet exists with that name");
        return;
    }
    if (sh->next == NULL && sh->prev == NULL) {
        sc_info("Cannot delete the only sheet of document");
        return;
    }
    if (! force && (count = count_sheet_refs(roman, sh, &first_sh, &first)) > 0) {
        sc_error("Sheet is used by %d cell%s of other sheets. First one: {\"%.40s\"}!%s%d. Use '!' to force",
            count, count == 1 ? "" : "s", first_sh->name, coltoa(first->col), first->row);
        return;
    }

    if (roman->cur_sh == sh) roman->cur_sh = sh->next != NULL ? sh->next : sh->prev;
    delete_sheet(roman, sh, 0);
    roman->modflg++;
    chg_mode('.');
    ui_update(TRUE);
    return;
}


/**
 * \brief delete_sheet()
 * \details delete content of a sheet and free its memory
 * \param[doc] struct roman *
 * \param[sh] struct sheet *
 * \param[flg_free] int
 * \return void
 */
void delete_sheet(struct roman * roman, struct sheet * sh, int flg_free) {
    REMOVE(sh, (roman->first_sh), (roman->last_sh), next, prev);

    // mark '->sheet to NULL' in all ents on yanklist that refers to this sheet
    struct ent_ptr * yl = get_yanklist();
    while (yl != NULL) {
        if (yl->sheet == sh) yl->sheet = NULL;
        if (! flg_free) remove_sheet_refs(yl->vp->expr, sh);
        yl = yl->next;
    }

    // reset marks that links to the sheet we are deleting
    clean_marks_by_sheet(sh);

    // if we are not exiting, nothing should keep pointing to this sheet
    if (! flg_free) {
        // cells of other sheets
        struct sheet * other;
        for (other = roman->first_sh; other != NULL; other = other->next) {
            int r, c;
            for (r = 0; r <= other->maxrow; r++)
                for (c = 0; c <= other->maxcol; c++) {
                    struct ent * p = *ATBL(other, other->tbl, r, c);
                    if (p != NULL) remove_sheet_refs(p->expr, sh);
                }
        }
        clean_search_by_sheet(sh);
#ifdef UNDO
        undo_remove_sheet(sh);
#endif
    }

    // free sheet
    erasedb(sh, flg_free); // clear sh and free on if flg_free is true

    // if we are deleting a sheet not at exit
    // we need to update references of ents of other sheets
    // that could refer to this one by rebuilding the graph.
    if (! flg_free) rebuild_graph();

    int row;
    for (row = 0; sh->tbl != NULL && row < sh->maxrows; row++) {
        if (sh->tbl[row] != NULL) {
            free(sh->tbl[row]);
            sh->tbl[row] = NULL;
        }
    }

    free(sh->tbl);
    free(sh->fwidth);
    free(sh->precision);
    free(sh->realfmt);
    free(sh->col_hidden);
    free(sh->col_frozen);
    free(sh->row_hidden);
    free(sh->row_frozen);
    free(sh->row_format);

    if (sh->name != NULL) {
        free(sh->name);
        sh->name = NULL;
    }
    free(sh);
    sh = NULL;
    return;
}

/**
 * \brief move_sheet_to_position()
 * \param[doc] roman struct
 * \param[position] 0-based position to move current sheet to
 * \return int 0 on success
 */
int move_sheet_to_position(struct roman * doc, int position) {
    struct sheet * sh = doc->cur_sh;
    int num_sheets = get_num_sheets(doc);
    if (num_sheets <= 1) return 0; // nothing to do

    if (position < 0) position = 0;
    if (position >= num_sheets) position = num_sheets - 1;

    // remove from list
    REMOVE(sh, doc->first_sh, doc->last_sh, next, prev);

    // now insert at position
    if (position == 0) {
        // insert at beginning
        INSERT_BEFORE(sh, doc->first_sh, doc->last_sh, next, prev);
    } else {
        // find the sheet before position
        struct sheet * prev = doc->first_sh;
        int i = 1;
        while (prev && i < position) {
            prev = prev->next;
            i++;
        }
        // now prev is the sheet at position-1, insert after it
        if (prev) {
            sh->next = prev->next;
            sh->prev = prev;
            if (prev->next) prev->next->prev = sh;
            prev->next = sh;
            if (sh->next == NULL) doc->last_sh = sh;
        } else {
            // shouldn't happen
            INSERT(sh, doc->first_sh, doc->last_sh, next, prev);
        }
    }
    return 0;
}

