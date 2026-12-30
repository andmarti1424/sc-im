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
 * \file marks.c
 * \author Andrés G. Martinelli <andmarti@gmail.com>
 * \date 28/05/2021
 * \brief source code for handling marks
 * NOTE: 'a' - 'z' = 26
 *       '0' - '1' = 10
 *             'a' = 97.
 */

#include <stdlib.h>
#include "marks.h"
#include "macros.h"
#include "tui.h"

#define NUM_MARKS 128

static struct mark * marks;

/**
 * \brief create_mark_array()
 * \details create structure to save the different marks.
 * \return none
 */
void create_mark_array() {
    marks = (struct mark *) calloc(NUM_MARKS, sizeof(struct mark) );
    return;
}


/**
 * \brief free_marks_array()
 * \return none
 */
void free_marks_array() {
    free(marks);
    marks = NULL;
    return;
}


/**
 * \brief Check if a character can be used as a mark, and show an error if not
 * \details The parameter is an int since it can be any wide character, or a special key.
 * \param[in] int c
 * \return 1 if it is valid. 0 otherwise
 */
static int is_valid_mark(int c) {
    // printable ASCII characters
    if (c >= ' ' && c < NUM_MARKS - 1) return 1;
    sc_error("Invalid mark");
    return 0;
}


/**
 * \brief Check if a mark refers to a range
 * \param[in] struct srange * r
 * \return 1 if so. 0 otherwise
 */
int is_range_marked(struct srange * r) {
    int i;
    if (marks == NULL) return 0;
    for (i = 0; i < NUM_MARKS; i++)
        if (marks[i].rng == r) return 1;
    return 0;
}


/**
 * \brief get_mark()
 * \details get a mark based on the corresponding char.
 * \param[in] int c
 * \return struct mark *. NULL if c can not be a mark. An error is shown.
 */
struct mark * get_mark(int c) {
    if (! is_valid_mark(c)) return NULL;
    return (marks + c);
}


/**
 * \brief save a range over a mark
 * \param[in] int c
 * \param[in] struct sheet * sh
 * \param[in] struct srange * s
 * \return none
 */
void set_range_mark(int c, struct sheet * sh, struct srange * s) {
    if (s == NULL || ! is_valid_mark(c)) return;
    int selected = s->selected;

    // the mark has to refer to the range before deleting the other ones that were created with it.
    // if not, this range would be freed too when it was created with the same mark
    (marks + c)->rng = s;

    // Delete marked ranges when recording a new one with same char
    del_ranges_by_mark(c);
    s->selected = selected;

    (marks + c)->sheet = sh;
    (marks + c)->row = -1;
    (marks + c)->col = -1;
    return;
}


/**
 * \brief set_cell_mark()
 * \param[in] int c
 * \param[in] struct sheet * sh
 * \param[in] int row
 * \param[in] int col
 * \return none
 */
void set_cell_mark(int c, struct sheet * sh, int row, int col) {
    if (! is_valid_mark(c)) return;

    // Delete marked ranges when recording a new one with same char
    del_ranges_by_mark(c);

    (marks + c)->sheet = sh;
    (marks + c)->rng = NULL;
    (marks + c)->row = row;
    (marks + c)->col = col;
    return;
}


/**
 * \brief fix_marks()
 * \details modify marks after some operations that modify the internal row or command.
 * such as delete a row or column.
 * \param[in] sheet
 * \param[in] deltar
 * \param[in] deltac
 * \param[in] row_desde
 * \param[in] row_hasta
 * \param[in] coldesde
 * \param[in] col_hasta
 * \return none
 */
void fix_marks(struct sheet * sh, int deltar, int deltac, int row_desde, int row_hasta, int col_desde, int col_hasta) {
    int i;
    for (i = 0; i < NUM_MARKS-1; i++) {
        struct mark * m = marks + i;
        if (m->row >= row_desde && m->row <= row_hasta &&
            m->col >= col_desde && m->col <= col_hasta &&
            m->sheet == sh) {
                m->row += deltar;
                m->col += deltac;
                if (m->row < 0) m->row = 0;
                if (m->col < 0) m->col = 0;
        }
    }
    return;
}

/**
 * \brief clean_marks_by_sheet()
 * \details clean the marks links to a sheet
 * \param[in] struct sheet * sh
 * \return none
 */
void clean_marks_by_sheet(struct sheet * sh) {
    int i;
    if (marks == NULL) return;
    for (i = 0; i < NUM_MARKS-1; i++) {
        struct mark * m = marks + i;
        if (m->sheet == sh) {
            m->sheet = NULL;
            m->row = 0;
            m->col = 0;
        }
    }
    return;
}
