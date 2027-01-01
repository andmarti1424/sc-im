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
 * \file TODO <filename>
 * \author Andrés G. Martinelli <andmarti@gmail.com>
 * \date 2017-07-18
 * \brief TODO Write a tbrief file description.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include <math.h>    // for rint

#include "xls.h"
#include "../sc.h"
#include "../cmds/cmds.h"
#include "../color.h"
#include "../macros.h"
#include "../xmalloc.h"
#include "../utils/string.h"
#include "../utils/serial_date.h"

/*
 * xls.h is part of libxls. make sure its installed and headers are in path.
 * build must be done with '-lxlsreader'
 */
#ifdef XLS
#include <xls.h>
#endif

extern struct session * session;

#ifdef XLS
enum { NOT_A_DATE, IS_DATE, IS_TIME };

/**
 * \brief Tell if a number format is the one of a date or a time
 * \param[in] pWB
 * \param[in] id number of the format
 * \return NOT_A_DATE, IS_DATE or IS_TIME
 */
static int get_date_type(xlsWorkBook * pWB, int id) {
    if ((id >= 14 && id <= 17) || id == 22) return IS_DATE;
    if ((id >= 18 && id <= 21) || id == 45 || id == 47) return IS_TIME;
    if (id < 164) return NOT_A_DATE;

    // custom formats. look for the format string, and which letters it uses
    int i, type = NOT_A_DATE;
    const char * p = NULL;
    for (i = 0; i < (int) pWB->formats.count; i++)
        if (pWB->formats.format[i].index == id) p = (char *) pWB->formats.format[i].value;
    if (p == NULL || ! strcasecmp(p, "General")) return NOT_A_DATE;

    for (; *p != '\0' && *p != ';'; p++) {
        if (*p == '"' || *p == '[') {                  // skip "text", [Red], [$-409]
            const char * end = strchr(p + 1, *p == '"' ? '"' : ']');
            if (end == NULL) break;
            // [h]:mm is not a time but a duration, that can be longer than a day
            if (*p == '[' && strspn(p + 1, "hHmMsS") == (size_t) (end - p - 1)) return NOT_A_DATE;
            p = end;
        } else if (*p == '\\' || *p == '_' || *p == '*') { // these take the next char as it is
            if (*++p == '\0') break;
        } else if (strchr("dDyY", *p)) {
            return IS_DATE;
        } else if (strchr("hHsS", *p)) {
            type = IS_TIME;
        }
    }
    return type;
}
#endif

/**
 * \brief TODO <brief function description>
 *
 * \details This function loads an excel file into tbl. As sc-im still
 * does not handle multiple sheets, if excel file has multiple sheets,
 * only the first one is read.
 *
 * \return -1 on error
 */
int open_xls(char * fname, char * encoding) {
#ifdef XLS
    struct roman * roman = session->cur_doc;
    struct sheet * sh = roman->cur_sh;

    // Read XLS file
    xlsWorkBook * pWB;
    xlsWorkSheet * pWS;
    int r, c; // they do not fit in a WORD after the last row
    pWB = xls_open(fname, encoding);

    wchar_t line_interp[FBUFLEN] = L"";
    struct ent * n;

    if (pWB == NULL) {
        sc_error("Error loading %s", fname);
        return -1;
    }

    pWS = xls_getWorkSheet(pWB, 0); //only the first sheet
    if (pWS == NULL) return -1;
    xls_parseWorkSheet(pWS);

    for (r = 0; r <= pWS->rows.lastrow; r++) { // rows
        for (c = 0; c <= pWS->rows.lastcol; c++) { // cols
            xlsCell * cell = xls_cell(pWS, r, c);
            if ((! cell) || (cell->isHidden)) continue;

            // TODO enable rowspan ?
            //if (cell->rowspan > 1) continue;

            struct st_xf_data * xf = &pWB->xfs.xf[cell->xf];

            //sc_debug("%d %d fmt:%d id:%x %d %d", r, c, xf->format, cell->id, cell->d, cell->l);

            // these are dates and times
            int type = NOT_A_DATE;
            if (cell->id == 0x27e || cell->id == 0x0BD || cell->id == 0x203 ||
                (cell->id == 0x06 && cell->l == 0)) // formula with a numeric result
                type = get_date_type(pWB, xf->format);

            if (type != NOT_A_DATE) {
                double local = cell->d;
                if (type == IS_DATE) local += (pWB->is1904 ? 1462 : 0) - SERIAL_EPOCH;
                // round to ms, or 04:04:04 could end as 04:04:03
                local = rint(local * 86400 * 1000) / 1000;

                swprintf(line_interp, FBUFLEN, L"let %s%d=%.15g", coltoa(c), r, local_to_epoch(local));
                send_to_interp(line_interp);
                n = lookat(sh, r, c);
                if (n->format) scxfree(n->format);
                const char * fmt = type == IS_DATE ? "d%d/%m/%Y" : "d%H:%M:%S";
                n->format = scxmalloc((unsigned) strlen(fmt) + 1);
                strcpy(n->format, fmt);
                continue;

            // display the value of the cell (either numeric or string)
            } else if (cell->id == 0x27e || cell->id == 0x0BD || cell->id == 0x203) {
                swprintf(line_interp, FBUFLEN, L"let %s%d=%.15g", coltoa(c), r, cell->d);

            } else if (cell->id == 0x06) { // formula
                if (cell->l == 0) {        // its a number
                    swprintf(line_interp, FBUFLEN, L"let %s%d=%.15g", coltoa(c), r, cell->d);
                } else {
                    if (!strcmp((char *) cell->str, "bool")) {          // its boolean, and test cell->d
                        swprintf(line_interp, FBUFLEN, L"label %s%d=\"%s\"", coltoa(c), r, (int) cell->d ? "true" : "false");
                    } else if (! strcmp((char *) cell->str, "error")) { // formula is in error
                        swprintf(line_interp, FBUFLEN, L"label %s%d=\"%s\"", coltoa(c), r, "error"); //FIXME
                    } else {
                        swprintf(line_interp, FBUFLEN, L"label %s%d=\"%s\"", coltoa(c), r, (char *) cell->str);
                    }
                }

            } else if (cell->str != NULL) {
                int pad_pos;
                if ((pad_pos = str_in_str((char *) cell->str, "\n")) != -1) ((char *) cell->str)[pad_pos] = '\0'; // For spanning
                // clean_carrier((char *) cell->str); // For spanning
                swprintf(line_interp, FBUFLEN, L"label %s%d=\"%s\"", coltoa(c), r, (char *) cell->str);
            } else {
                swprintf(line_interp, FBUFLEN, L"label %s%d=\"%s\"", coltoa(c), r, "");
            }
            send_to_interp(line_interp);
        }
    }
    xls_close_WS(pWS);
    xls_close_WB(pWB);
    auto_fit(sh, 0, sh->maxcols - 1, DEFWIDTH);
    return 0;
#else
    return -1;
#endif
}
