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
 * \file yank.c
 * \author Andrés G. Martinelli <andmarti@gmail.com>
 * \date 2025-05-05
 * \brief TODO Write a tbrief file description.
 *
 * \details Yanklist doesn't keep references to 'ent' elements, it
 * creates new nodes.The yanklist is constantly cleaned out. Example: When
 * removing 'ent' elements with `dc`, the original ones are removed
 * and new elements are created in the yanklist. Important: each 'ent'
 * element should keep a row and col.
 */

#include "sc.h"
#include "stdlib.h"
#include "marks.h"
#include "macros.h"
#include "color.h"
#include "cmds/cmds.h"
#include "conf.h"
#include "yank.h"
#include "graph.h"
#include "function.h"
#include "xmalloc.h" // for scxfree

#ifdef UNDO
#include "undo.h"
#endif

extern struct ent * forw_row(struct sheet * sh, int arg);
extern struct ent * back_row(struct sheet * sh, int arg);
extern struct ent * forw_col(struct sheet * sh, int arg);
extern struct ent * back_col(struct sheet * sh, int arg);
extern struct session * session;

int yank_arg;                 // number of rows and columns yanked. Used for commands like `4yr`
char type_of_yank;            // yank type. c=col, r=row, a=range, e=cell, '\0'=no yanking
static struct ent_ptr * yanklist;
struct ent_ptr * yanklist_tail;   // so we can always add ents at the end of the list easily
unsigned int yanked_cells = 0;// keeping this helps performance
static int yank_tlrow = 0;    // top left cell of the yanked area
static int yank_tlcol = 0;


/**
 * \brief init_yanklist()
 * \return none
 */
void init_yanklist() {
    yanked_cells = 0;
    type_of_yank = YANK_NULL;
    yanklist = NULL;
    yanklist_tail = NULL;
}


/**
 * \brief Return the yanklist
 * \return struct ent *
 */
struct ent_ptr * get_yanklist() {
    return yanklist;
}


/**
 * \brief Remove elements from the yanklist and free its memory
 * \return none
 */
void free_yanklist () {
    if (yanklist == NULL) return;

    // free each ent content
    struct ent_ptr * r = yanklist;
    struct ent_ptr * e;
    while (r != NULL) {
        e = r->next;
        clearent(r->vp);
        r = e;
    }
    free(yanklist->vp); // free ents
    yanklist->vp = NULL;

    // free yanklist ent_ptr
    free(yanklist);
    yanked_cells = 0;
    yanklist = NULL;
    yanklist_tail = NULL;
    return;
}

/**
 * \brief Add an already alloc'ed 'ent_ptr' element to the yanklist
 * yanklist_tail is pointer to the last ent in the list
 * \param[in] item 'ent' element to add to the yanklist
 * \return none
 */
void add_ent_to_yanklist(struct ent_ptr * item) {
    yanked_cells++;

   // If yanklist is empty, insert at the beginning
    if (yanklist == NULL) {
        yanklist = item;
        yanklist_tail = item;
        return;
    }

    // If yanklist is NOT empty, insert it at the end
    yanklist_tail->next = item;
    yanklist_tail = item;
    return;
}


/**
 * \brief Yank a range of ents of a given range of a sheet
 * \param[in] struct sheet * sh
 * \param[in] tlrow
 * \param[in] tlcol
 * \param[in] brrow
 * \param[in] brcol
 * \param[in] type yank type. c=col, r=row, a=range, e=cell. '\0'=no yanking,
 * 's' sort. Used for pasting.
 * \param[in] arg number of rows or columns yanked. Used in commands like
 * '4yr'. Used for pasting.
 * \return none
 */
void yank_area(struct sheet * sh, int tlrow, int tlcol, int brrow, int brcol, char type, int arg) {
    int r,c;
    type_of_yank = type;
    yank_arg = arg;
    yank_tlrow = tlrow;
    yank_tlcol = tlcol;
    free_yanklist();
    int ignore_hidden = get_conf_int("ignore_hidden");

    struct ent * e_ori;

    // in rows and columns, the empty cells that are after the last one with something are not needed
    if (type == YANK_ROW || type == YANK_COL) {
        int last = type == YANK_ROW ? tlcol : tlrow;
        for (r = tlrow; r <= brrow; r++)
            for (c = tlcol; c <= brcol; c++)
                if (*ATBL(sh, sh->tbl, r, c) != NULL) last = type == YANK_COL ? r : c > last ? c : last;
        if (type == YANK_ROW) brcol = last;
        else brrow = last;
    }

    // ask for memory to keep struct ent_ptr * and struct ent * for the whole range
    unsigned int size = (unsigned int) (brrow-tlrow+1) * (unsigned int) (brcol-tlcol+1);
    struct ent_ptr * y_cells = (struct ent_ptr *) calloc(size, sizeof(struct ent_ptr));
    struct ent * y_cells_vp = (struct ent *) calloc(size, sizeof(struct ent));


    // work on issue 674
    // if ignore_hidden is set we need to keep the number of hidden rows in case
    long hid = 0;

    for (r = tlrow; r <= brrow; r++) {
        if (sh->row_hidden[r]) { hid++; continue; }
        for (c = tlcol; c <= brcol; c++) {
            e_ori = *ATBL(sh, sh->tbl, r, c);

            if (e_ori == NULL && type == YANK_SORT) continue;

            // initialize the 'ent'
            y_cells->vp = y_cells_vp++;
            cleanent(y_cells->vp);

            // Copy 'e_ori' contents to 'y_cells' ent
            y_cells->sheet = sh;
            // the empty cells are kept too: when pasting, they replace what is in the destination
            if (e_ori != NULL) copyent(y_cells->vp, sh, e_ori, 0, 0, 0, 0, 0, 0, 0);

            // Important: each 'ent' element keeps the corresponding row and col
            (y_cells)->vp->row = r;
            (y_cells)->vp->col = c;

            // work on issue 674
            // if ignore_hidden is set we subtract that number to the internal row so all the pasted rows are
            // adjacent. this is a special case when we're pulling hidden rows and we want to ignore those hidden ranges
            // (example if yanking a result of a filter)
            // when sorting, the original row of each cell is needed
            if (ignore_hidden && type != YANK_SORT) (y_cells)->vp->row -= hid;

            add_ent_to_yanklist(y_cells++);
        }
    }
    // this takes care of a potential memory leak if no ent was added to yanklist
    // for instance when deleting empty row
    if (! yanked_cells) {
        free(y_cells);
        free(y_cells_vp);
    }
    return;
}


/**
 * \brief Get the position where a yanked cell has to be pasted
 * \param[in] p yanked cell
 * \param[in] diffr
 * \param[in] diffc
 * \param[in] type_paste
 * \param[out] r
 * \param[out] c
 * \return none
 */
static void paste_position(struct ent * p, int diffr, int diffc, int type_paste, int * r, int * c) {
    *r = (type_paste == YANK_TRANSPOSE ? p->col : p->row) + diffr;
    *c = (type_paste == YANK_TRANSPOSE ? p->row : p->col) + diffc;
    return;
}


/**
 * \brief Check if a yanked cell is empty, and pasting it does not change anything
 * \param[in] sh sheet where it is pasted
 * \param[in] p yanked cell
 * \param[in] r row where it is pasted
 * \param[in] c column where it is pasted
 * \param[in] over_cells: set if it is pasted over other cells. If not, the row or the column was just inserted
 * \return 1 if so
 */
static int nothing_to_paste(struct sheet * sh, struct ent * p, int r, int c, int over_cells) {
    if (p->flags & (is_valid | is_locked) || p->label || p->expr || p->format || p->ucolor || p->pad) return 0;
    return ! over_cells || r >= sh->maxrows || c >= sh->maxcols || *ATBL(sh, sh->tbl, r, c) == NULL;
}


/**
 * \brief paste_yanked_ents()
 *
 * \details This function is used for pasting ents that were yanked
 * with yr, yc, dr, or dc. It is also used for sorting.
 * If above == 1, paste is done above current row or the
 * right of the current column. Ents that were yanked using yy or yanked
 * ents of a range, are always pasted over currow and curcol positions
 * of the given sheet.
 * diffr: difference between current rows and the yanked 'ent'
 * diffc: difference between current columns and the yanked 'ent'
 * When sorting, rwo and col values can vary from yank to paste
 * time, so diffr should be zero.
 * When implementing column sorting, diffc should be zero as well!
 * type indicates if pasting format only, valuue only for the
 * whole content.
 * type_paste: c=col, r=row, a=range, e=cell, '\0'=no yanking, t=transpose
 * When transposing, rows and columns that were yanked with yr or yc are pasted
 * as a range: over currow and curcol, and without inserting anything.
 *
 * \param[in] struct sheet * sh
 * \param[in] above
 * \param[in] type_paste
 *
 * \return -1 if locked cells are found
 * \return -2 if a transposed range does not fit in the sheet
 * \return 0 otherwise
 */
int paste_yanked_ents(struct sheet * sh, int above, int type_paste) {
    struct roman * roman = session->cur_doc;
    if (yanklist == NULL) return 0;

    struct ent_ptr * yl = yanklist;
    struct ent_ptr * yll, * last = NULL;
    int diffr = 0, diffc = 0 , ignorelock = 0;
    int r, c;
    int inserted = 0; // set if rows or columns were inserted to paste over them

    extern struct ent_ptr * deps;
    if (yl->sheet == NULL) yl->sheet = roman->cur_sh;

#ifdef UNDO
    create_undo_action();
#endif

    if (type_of_yank == YANK_SORT) {                   // paste a range that was yanked in the sort function
        diffr = 0;
        diffc = sh->curcol - yl->vp->col;
        ignorelock = 1;

    } else if (type_paste == YANK_TRANSPOSE) {         // paste transposed. rows and columns yanked are pasted as a range
        diffr = sh->currow - yank_tlcol;
        diffc = sh->curcol - yank_tlrow;

    } else if (type_of_yank == YANK_RANGE || type_of_yank == YANK_CELL) { // paste cell or range
        diffr = sh->currow - yl->vp->row;
        diffc = sh->curcol - yl->vp->col;

    } else if (type_of_yank == YANK_ROW && sh == yl->sheet) {             // paste row
        int c = yank_arg;
        inserted = 1;
        while (c--) above ? insert_row(sh, 0) : insert_row(sh, 1);
        if (! above) sh->currow = forw_row(sh, 1)->row;                   // paste below
        diffr = sh->currow - yl->vp->row;
        diffc = 0;
        fix_marks(sh, yank_arg, 0, sh->currow, sh->maxrow, 0, sh->maxcol);
#ifdef UNDO
        save_undo_range_shift(yank_arg, 0, sh->currow, 0, sh->currow - 1 + yank_arg, sh->maxcol);
#endif

    } else if (type_of_yank == YANK_COL) {             // paste col
        int c = yank_arg;
        inserted = 1;
        while (c--) above ? insert_col(sh, 1) : insert_col(sh, 0);        // insert cols to the right if above or to the left
        diffr = 0;
        diffc = sh->curcol - yl->vp->col;
        fix_marks(sh, 0, yank_arg, 0, sh->maxrow, sh->curcol, sh->maxcol);
#ifdef UNDO
        save_undo_range_shift(0, yank_arg, 0, sh->curcol, sh->maxrow, sh->curcol - 1 + yank_arg);
#endif
    }

    // use a list with just the cells that change something
    int over_cells = type_of_yank == YANK_RANGE || type_of_yank == YANK_CELL || type_paste == YANK_TRANSPOSE;
    struct ent_ptr * to_paste = (struct ent_ptr *) scxmalloc(yanked_cells * sizeof(struct ent_ptr));
    int n = 0;
    for (yll = yl; yll != NULL; yll = yll->next) {
        paste_position(yll->vp, diffr, diffc, type_paste, &r, &c);
        if (type_of_yank != YANK_SORT && nothing_to_paste(sh, yll->vp, r, c, over_cells)) continue;
        to_paste[n] = *yll;
        to_paste[n].next = NULL;
        if (last != NULL) last->next = &to_paste[n];
        last = &to_paste[n++];
    }
    yl = yll = n ? to_paste : NULL;

    // paste cell or range
    if (type_of_yank == YANK_RANGE || type_of_yank == YANK_CELL || type_paste == YANK_TRANSPOSE) {
        // first check if there are any locked cells over destination
        // if so, just return
        while (yll != NULL) {
            paste_position(yll->vp, diffr, diffc, type_paste, &r, &c);
            if (type_paste == YANK_TRANSPOSE && (r >= MAXROWS || c >= ABSMAXCOLS)) {
                sc_error("The transposed range does not fit in the sheet. Nothing changed");
#ifdef UNDO
                dismiss_undo_item(NULL);
#endif
                scxfree((char *) to_paste);
                return -2;
            }
            checkbounds(sh, &r, &c);
            if (any_locked_cells(sh, r, c, r, c)) {
#ifdef UNDO
                dismiss_undo_item(NULL);
#endif
                scxfree((char *) to_paste);
                return -1;
            }
            yll = yll->next;
        }
    }
    // its really needed to save deps of yanked ents?
    ents_that_depends_on_list(sh, yl, diffr, diffc, type_paste == YANK_TRANSPOSE);

#ifdef UNDO
    // ask for memory to save the entire yanklist (and its dependencies) in the undo struct
    // note that the yanked ents could share dependencies.
    struct ent_ptr * y_cells = (struct ent_ptr *) calloc(2*(yanked_cells + (deps != NULL ? deps->vf : 0)), sizeof(struct ent_ptr));
    save_yl_pointer_after_calloc(y_cells);

    // save in undo the dependent ents before the paste
    copy_to_undostruct(sh, 0, 0, -1, -1, UNDO_DEL, HANDLE_DEPS, &y_cells);
#endif

    // before pasting, take out the current content of all the destination: it must not be
    // mixed with the pasted cells when looking for circular references
    for (yll = yl; yll != NULL; yll = yll->next) {
        paste_position(yll->vp, diffr, diffc, type_paste, &r, &c);
#ifdef UNDO
        // the cells that were inserted did not exist before
        if (! inserted) copy_cell_to_undostruct(y_cells++, sh, lookat(sh, r, c), UNDO_DEL);
#endif
        if (type_paste == YANK_RANGE || type_paste == YANK_SORT || type_paste == YANK_TRANSPOSE) {
            // the ent is kept, since the formulas of other cells can refer to it
            if (ignorelock || ! any_locked_cells(sh, r, c, r, c)) empty_cell(sh, r, c);
        } else if (type_paste != YANK_FORMAT)
            GraphRemoveEdges(sh, lookat(sh, r, c));
    }

    // paste each ent in yank list. here they are evaluated just to have their dependencies
    int autocalc = get_conf_int("autocalc");
    if (autocalc) hold_external++;
    struct ent_ptr * yl_first = yl;
    while (yl != NULL) {
        if (yl->sheet == NULL) yl->sheet = roman->cur_sh;
        paste_position(yl->vp, diffr, diffc, type_paste, &r, &c);

        struct ent * destino = lookat(sh, r, c);

        if (type_paste == YANK_RANGE || type_paste == YANK_SORT) {
            (void) copyent(destino, sh, yl->vp, 0, 0, 0, 0, 0, 0, 0);
        } else if (type_paste == YANK_FORMAT) {
            (void) copyent(destino, sh, yl->vp, 0, 0, 0, 0, 0, 0, 'f');
        } else if (type_paste == YANK_VALUE) {
            (void) copyent(destino, sh, yl->vp, 0, 0, 0, 0, 0, 0, 'v');
            if (yl->sheet == sh && yl->vp->row == destino->row && yl->vp->col == destino->col) {
                efree(destino->expr);
                destino->expr = NULL;
            }
        } else if (type_paste == YANK_REF) {
            (void) copyent(destino, sh, yl->vp, diffr, diffc, 0, 0, sh->maxrows, sh->maxcols, 'c');
        } else if (type_paste == YANK_TRANSPOSE) {
            (void) copyent(destino, sh, yl->vp, 0, 0, 0, 0, 0, 0, 0);
        }
        // copyent sets the position of the yanked cell
        destino->row = r;
        destino->col = c;

        /******************** this might be put outside the loop  */
        // if so, use EvalRange
        // sync and then eval.
        //sync_refs(sh);

        if (destino->expr) {
            syncref(sh, destino->expr);
            // this is done even with noautocalc. if not, the cell would not be in the graph and '@' would not update it
            EvalJustOneVertex(sh, destino, 1);
            //EvalRange(destino->row, destino->col, destino->row, destino->col);
        }
        /*******************/
        yl = yl->next;
    }

    if (autocalc) hold_external--;

    // eval again, once all the ents are in their place
    int i;
    for (i = 0; deps != NULL && i < deps->vf; i++) syncref(deps[i].sheet, deps[i].vp->expr);
    if (inserted) {
        // there might be ranges that include the new cells
        rebuild_graph_and_eval();
    } else if (get_conf_int("autocalc"))
        EvalList(sh, yl_first, diffr, diffc, type_paste == YANK_TRANSPOSE);

#ifdef UNDO
    for (yll = yl_first; yll != NULL; yll = yll->next) {
        paste_position(yll->vp, diffr, diffc, type_paste, &r, &c);
        copy_cell_to_undostruct(y_cells++, sh, lookat(sh, r, c), UNDO_ADD);
    }
#endif

#ifdef UNDO
    // save in undo the dependent ents after the paste
    copy_to_undostruct(sh, 0, 0, -1, -1, UNDO_ADD, HANDLE_DEPS, &y_cells);
#endif

    //rebuild_graph();
    //if (get_conf_int("autocalc")) EvalAll();
    roman->modflg++;

#ifdef UNDO
    end_undo_action();
    if (deps != NULL) free(deps);
    deps = NULL;
#endif
    scxfree((char *) to_paste);
    return 0;
}
