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
 * \file subtotal.c
 * \author Andrés G. Martinelli <andmarti@gmail.com>
 * \date 2017-07-18
 * \brief TODO Write a tbrief file description.
 */

#include <wchar.h>
#include <string.h>
#include "../sc.h"
#include "../macros.h"
#include "../cmds/cmds.h"
#include "shift.h"
#include "../tui.h"
#include "../graph.h"
#include "../undo.h"
#include <time.h>

/*
#include <sys/types.h>
#include <stdio.h>
#include <ctype.h>
#include <stdlib.h>
#include <unistd.h>

#include "yank.h"
#include "conf.h"
#include "color.h"
#include "xmalloc.h" // for scxfree
*/

extern struct session * session;

/**
 * \brief Check if two cells are of the same group
 * \details The group is a text, a number, or empty
 * \return 1 if both are the same. 0 if not
 */
static int same_group(struct ent * p, struct ent * q) {
    char * lp = p != NULL ? p->label : NULL, * lq = q != NULL ? q->label : NULL;
    if (lp != NULL || lq != NULL) return lp != NULL && lq != NULL && ! strcmp(lp, lq);

    int vp = p != NULL && p->flags & is_valid, vq = q != NULL && q->flags & is_valid;
    return (vp && vq) ? p->v == q->v : vp == vq;
}


/**
 * \brief Get the name of a group, to use it in a string of a command
 * \param[in] p cell
 * \param[out] name
 * \param[in] size of name
 * \return none
 */
static void group_name(struct ent * p, char * name, int size) {
    int n = 0;
    name[0] = '\0';
    if (p == NULL) return;

    if (p->label != NULL) {
        char * c;
        // labels already have a backslash before the quotes that were entered. add it if there is not
        for (c = p->label; *c && n < size - 2; c++) {
            if (*c == '"' && (c == p->label || *(c-1) != '\\')) name[n++] = '\\';
            name[n++] = *c;
        }
        name[n] = '\0';
    } else if (p->flags & is_valid) {
        time_t t = (time_t) p->v;
        struct tm * tm = p->format && p->format[0] == 'd' ? localtime(&t) : NULL;
        if (tm == NULL || ! strftime(name, size, p->format + 1, tm)) snprintf(name, size, "%.15g", p->v);
    }
    return;
}


/**
 * \brief TODO  Document subtotal()
 *
 * \details Example command: subtotal A @sum C. If you want to replace a presxistant
 * subtotals, you should use: rsubtotal A @sum C.
 *
 * \param[in] r used in defining the range of the data to be rearranged with subtotals
 * \param[in] c used in defining the range of the data to be rearranged with subtotals
 * \param[in] rf used in defining the range of the data to be rearranged with subtotals
 * \param[in] cf used in defining the range of the data to be rearranged with subtotals
 * \param[in] group_col
 * \param[in] operation the operation to be done over the group can be one of the
 * following: @sum, @prod, @avg, @count, @stddev, @max, @min
 * \param[in] ope_col the operation column
 * \param[in] replace_subtotal
 *
 * \return none
 */

int subtotal(int r, int c, int rf, int cf, int group_col, char * operation, int ope_col, int replace_subtotals) {
    struct roman * roman = session->cur_doc;
    struct sheet * sh = roman->cur_sh;
    // check ope_col and group_col are valid
    if (ope_col < c || ope_col > cf || group_col < c || group_col > cf) return -1;

    // check if they are headers in first row
    struct ent * p, * q;
    int headers_in_first_row = 0;
    if ((p = *ATBL(sh, sh->tbl, r, ope_col)) && p->label &&
        ((q = *ATBL(sh, sh->tbl, r+1, ope_col)) == NULL || ! q->label)) headers_in_first_row=1;

#ifdef UNDO
    // all of this is just one change
    begin_undo_group();
#endif

    // group by text, and then by number. empty cells go at the end
    wchar_t cline [BUFFERSIZE];
    swprintf(cline, BUFFERSIZE, L"+$%s", coltoa(group_col));
    swprintf(cline + wcslen(cline), BUFFERSIZE - wcslen(cline), L";+#%s", coltoa(group_col));

    // sort the range
    extern wchar_t interp_line[BUFFERSIZE];
    swprintf(interp_line, BUFFERSIZE, L"sort %s%d:", coltoa(c), r + headers_in_first_row);
    swprintf(interp_line + wcslen(interp_line), BUFFERSIZE - wcslen(interp_line), L"%s%d \"%ls\"", coltoa(cf), rf, cline);
    send_to_interp(interp_line);

    // traverse the range and replace subtotals
    //
    // TODO replace subtotals only if replace_subtotals is set
    int i, j, is_subtotal_row;
    extern int cmd_multiplier;
    //if (replace_subtotals) {
    for (i=r+headers_in_first_row; i <= rf; i++) {
        is_subtotal_row=0;
        for (j=c; j<=cf; j++) {
            p = *ATBL(sh, sh->tbl, i, j);
            if (p && p->label && p->label[0] == '+' && p->label[1] == '@') { is_subtotal_row=1; break; }
        }
        if (is_subtotal_row) {
           cmd_multiplier = 1;
           shift(sh, i, c, i, cf, L'k');
           i--;
           rf--;
        }
    }
    //}

    // traverse the range and add subtotals
    int new_rows = 0;
    wchar_t cmd[BUFFERSIZE];
    char name[BUFFERSIZE/2];
    int row_start_range = r + headers_in_first_row;
    for (i=r+headers_in_first_row+1; i <= rf + new_rows + 1; i++) {
        p = *ATBL(sh, sh->tbl, i-1, group_col);
        q = *ATBL(sh, sh->tbl, i, group_col);

        // TODO ignore preexistance subtotals by default

        if (i == rf + new_rows + 1 || ! same_group(p, q)) {
           group_name(p, name, BUFFERSIZE/2);
           cmd_multiplier = 1;
           shift(sh, i, c, i, cf, L'j');

           swprintf(cmd, BUFFERSIZE, L"rightstring %s%d = \"+%s(%s)\"", coltoa(group_col), i, operation, name);
           send_to_interp(cmd);

           swprintf(cmd, BUFFERSIZE, L"let %s%d = %s(%s%d:%s%d)", coltoa(ope_col), i, operation,
           coltoa(ope_col), row_start_range, coltoa(ope_col), i-1);
           send_to_interp(cmd);
           EvalRange(sh,i,ope_col,i,ope_col);
           valueize_area(sh, i, ope_col, i, ope_col);
           new_rows++;
           i++;
           row_start_range = i;
        }
    }

#ifdef UNDO
    end_undo_group();
#endif
    return 0;
}
