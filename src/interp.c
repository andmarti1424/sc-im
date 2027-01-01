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
 * \file interp.c
 * \author Andrés G. Martinelli <andmarti@gmail.com>
 * \date 24/05/2021
 * \brief source file that implements the eval seval functions
 * Based on SC
 *
 * \details Expression interpreter and assorted support routines
 * \details Original by James Gosling, September 1982
 * \details Modified by Mark Weiser and Bruce Israel, University of Maryland
 * \details More mods Robert Bond, 12/86
 * \details More mods by Alan Silverstein, 3-4/88.
 */

#include <sys/types.h>
#include <signal.h>
#include <setjmp.h>
#include <ctype.h>
#include <errno.h>
#include <time.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#include <regex.h>
#ifdef IEEE_MATH
#include <ieeefp.h>
#endif

#include "sc.h"
#include "macros.h"
#include "cmds/cmds.h"
#include "format.h"
#include "conf.h"
#include "file.h"      // for cell_error_name
#include "tui.h"
#include "range.h"
#include "xmalloc.h" // for scxfree
#ifdef USELOCALE
#include <locale.h>
#include <langinfo.h>
#endif
#include "lex.h"     // for atocol
#include "function.h"
#include "sheet.h"
#include "interp.h"
#include "utils/string.h"
#include "trigger.h"
#ifdef XLUA
#include "lua.h"
#endif
#ifdef UNDO
#include "undo.h"
#endif
#include "graph.h"
#include "utils/dictionary.h"

extern int find_range(char * name, int len, struct ent * lmatch, struct ent * rmatch, struct range ** rng);
extern bool decimal;      /* Set if there was a decimal point in the number */
extern struct session * session;
extern graphADT graph;
extern WINDOW * input_win;

void exit_app(int signum);
double fn1_eval(double (*fn)(double), double arg);
double fn2_eval(double (*fn)(double, double), double arg1, double arg2);
int    constant      (struct enode * e);
void   copydbuf      (int deltar, int deltac);
void   decompile     (struct enode * e, int priority);
void   index_arg     (char * s, struct enode * e);
void   list_arg      (char * s, struct enode * e);
void   one_arg       (char * s, struct enode * e);
void   range_arg     (char * s, struct enode * e);
void   three_arg     (char * s, struct enode * e);
void   two_arg       (char * s, struct enode * e);
void   two_arg_index (char * s, struct enode * e);

static int circular_error;  /* set by eval() if the error is a circular reference */
int exprerr;              /* Set by eval() and seval() if expression errors. 2 if a text was expected */
double prescale = 1.0;    /* Prescale for constants in let() */
int gmyrow = -1, gmycol = -1;       /* globals used to implement @myrow, @mycol cmds */
int rowoffset = 0, coloffset = 0;    /* row & col offsets for range functions */
jmp_buf fpe_save;
int    cellerror = CELLOK;    /**< is there an error in this cell */

struct go_save gs = { .g_type = G_NONE }; /* Use this structure to save the last 'g' command */

/***********************************************************************************************/

/**
 * \brief Get the cell that @nval and @sval refer to
 * \details The arguments are the column and the row, or the sheet, the column and the row. The cell is added
 * to the graph. It can be other each time, so that does not depend on rebuild_graph.
 * \param[in] sh sheet of the formula. It is also the one of the cell if there are just two arguments
 * \param[in] ent cell of the formula, or NULL
 * \param[in] e @nval or @sval
 * \param[in] rebuild_graph
 * \return the cell. NULL if it is out of range, or if there is an error
 */
static struct ent * cell_by_name(struct sheet * sh, struct ent * ent, struct enode * e, int rebuild_graph) {
    struct sheet * cell_sh = sh;
    struct enode * col = e->e.o.left, * row = e->e.o.right;
    if (ent && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);

    if (row->op == ',') {
        char * name = seval(sh, ent, col, rebuild_graph);
        cell_sh = search_sheet(session->cur_doc, name);
        if (name) scxfree(name);
        col = row->e.o.left;
        row = row->e.o.right;
    }

    char * colstr = seval(sh, ent, col, rebuild_graph);
    double rowdoub = eval(sh, ent, row, rebuild_graph);
    if (cell_sh == NULL) { // the formula is kept, as the sheet could be created later
        if (colstr) scxfree(colstr);
        cellerror = CELLREF;
        return NULL;
    }

    struct ent * ep = getent(cell_sh, colstr, rowdoub, 1); // colstr is freed here
    if (ent == NULL || ep == NULL) return ep;
    if (cell_sh == sh && ep->row == ent->row && ep->col == ent->col) {
        sc_error("Circular reference in %s (cell %s%d)", e->op == NVAL ? "eval" : "seval", coltoa(ep->col), ep->row);
        circular_error = 1;
        cellerror = CELLERROR;
        return NULL;
    }
    GraphAddEdge(getVertex(graph, sh, lookat(sh, ent->row, ent->col), 1), getVertex(graph, cell_sh, ep, 1));
    return ep;
}


/**
 * \brief eval()
 * \param[in] ent
 * \param[in] e
 * \return double
 */
double eval(struct sheet * sh, struct ent * ent, struct enode * e, int rebuild_graph) {
    if (rebuild_graph && ent == NULL) {
      sc_error("Cannot rebuild graph with NULL ent");
    }

//  if (cellerror == CELLERROR || (ent && ent->cellerror == CELLERROR)) {
//  if (cellerror == CELLERROR) {
//      return (double) 0;
//  }
    if (e == (struct enode *) 0) {
        cellerror = CELLINVALID;
        return (double) 0;
    }

    switch (e->op) {
    case '+':    return (eval(sh, ent, e->e.o.left, rebuild_graph) + eval(sh, ent, e->e.o.right, rebuild_graph));
    case '-':    {
            double l, r;
            l = eval(sh, ent, e->e.o.left, rebuild_graph);
            r = eval(sh, ent, e->e.o.right, rebuild_graph);
            return l - r;
            }
    case '*':    return (eval(sh, ent, e->e.o.left, rebuild_graph) * eval(sh, ent, e->e.o.right, rebuild_graph));
    case '/':    {
            double num, denom;
            num = eval(sh, ent, e->e.o.left, rebuild_graph);
            denom = eval(sh, ent, e->e.o.right, rebuild_graph);
            if (cellerror) {
                if (cellerror != CELLREF) cellerror = CELLINVALID;
                return ((double) 0);
            } else
            if (denom)
                return (num/denom);
            else {
                cellerror = CELLERROR;
                return ((double) 0);
            }
    }
    case '%':    {
            double num, denom;
            num = floor(eval(sh, ent, e->e.o.left, rebuild_graph));
            denom = floor(eval(sh, ent, e->e.o.right, rebuild_graph));
            if (denom)
                return (num - floor(num/denom)*denom);
            else {
                cellerror = CELLERROR;
                return ((double) 0);
            }
    }
    case '^':    return (fn2_eval(pow,eval(sh, ent, e->e.o.left, rebuild_graph),eval(sh, ent, e->e.o.right, rebuild_graph)));
    case '<':    return (eval(sh, ent, e->e.o.left, rebuild_graph) < eval(sh, ent, e->e.o.right, rebuild_graph));
    case '=':    {
            double l, r;
            l = eval(sh, ent, e->e.o.left, rebuild_graph);
            r = eval(sh, ent, e->e.o.right, rebuild_graph);
            return (l == r);
            }
    case '>':    return (eval(sh, ent, e->e.o.left, rebuild_graph) > eval(sh, ent, e->e.o.right, rebuild_graph));
    case '&':    return (eval(sh, ent, e->e.o.left, rebuild_graph) && eval(sh, ent, e->e.o.right, rebuild_graph));
    case '|':    return (eval(sh, ent, e->e.o.left, rebuild_graph) || eval(sh, ent, e->e.o.right ,rebuild_graph));
    case IF:
    case '?':    return eval(sh, ent, e->e.o.left, rebuild_graph) ? eval(sh, ent, e->e.o.right->e.o.left, rebuild_graph)
                        : eval(sh, ent, e->e.o.right->e.o.right, rebuild_graph);
    case 'm':    return (-eval(sh, ent, e->e.o.left, rebuild_graph));
    case 'f':    {
            int rtmp = rowoffset;
            int ctmp = coloffset;
            double ret;
            rowoffset = coloffset = 0;
            ret = eval(sh, ent, e->e.o.left, rebuild_graph);
            rowoffset = rtmp;
            coloffset = ctmp;
            return (ret);
            }
    case 'F':    return (eval(sh, ent, e->e.o.left, rebuild_graph));
    case '!':    return (eval(sh, ent, e->e.o.left, rebuild_graph) == 0.0);
    case ';':    return (((int) eval(sh, ent, e->e.o.left, rebuild_graph) & 7) +
                (((int) eval(sh, ent, e->e.o.right, rebuild_graph) & 7) << 3));

    case O_CONST:
            if (! isfinite(e->e.k)) {
                e->op = ERR_;
                e->e.k = (double) 0;
                cellerror = CELLERROR;
            }
            // Changed 06/03/2021 for #issue 499
            if (ent && ent->expr != NULL && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
            return (e->e.k);

    case GETENT:
            ;
            int r = eval(sh, ent, e->e.o.left, rebuild_graph);
            int c = eval(sh, ent, e->e.o.right, rebuild_graph);
            if (r < 0 || c < 0) {
                sc_debug("@getent shouldn't be called with negative parameters %d %d", r, c);
                return (double) 0;
            }
            struct ent * vp = *ATBL(sh, sh->tbl, r, c);
            if (ent && vp && ent->row == vp->row && ent->col == vp->col) {
                    sc_error("Circular reference in eval (cell %s%d)", coltoa(vp->col), vp->row);
                    circular_error = 1;
                    cellerror = CELLERROR;
                    return (double) 0;
            }
            if (ent && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
            if (ent && vp) GraphAddEdge(getVertex(graph, sh, lookat(sh, ent->row, ent->col), 1), getVertex(graph, sh, lookat(sh, vp->row, vp->col), 1));
            if (vp && vp->flags & is_valid) return (vp->v);
            return (double) 0;

    case O_VAR:    {
            struct ent * vp = e->e.v.vp;
            struct sheet * sh_vp = e->e.v.sheet;
            if (sh_vp == NULL) sh_vp = sh;
            //sc_debug("var %d %d", vp->row, vp->col);
            //if (vp && ent && vp->row == ent->row && vp->col == ent->col && !(vp->flags & is_deleted) ) {
            if (vp && ent && vp == ent && !(vp->flags & is_deleted) ) {
                sc_error("Circular reference in eval (cell %s%d)", coltoa(vp->col), vp->row);
                circular_error = 1;
                //ERR propagates. comment to make it not to.
                cellerror = CELLERROR;

                //ent->cellerror = CELLERROR;
                GraphAddEdge( getVertex(graph, sh, lookat(sh, ent->row, ent->col), 1), getVertex(graph, sh_vp, lookat(sh_vp, vp->row, vp->col), 1) ) ;
                return (double) 0;
            }
            // in the condition of @sum(A0:A9,A0>5) the cell is other one. see below
            if (vp && vp->cellerror == CELLERROR && !(vp->flags & is_deleted) && ! rowoffset && ! coloffset) {
                // here we store the dependences in a graph
                if (ent && vp) GraphAddEdge( getVertex(graph, sh, lookat(sh, ent->row, ent->col), 1),
                                             getVertex(graph, sh_vp, lookat(sh_vp, vp->row, vp->col), 1) ) ;

                //does not change reference to @err in expression
                //uncomment to do so
                //e->op = ERR_;

                //ERR propagates. comment to make it not to.
                cellerror = CELLERROR;
                return (double) 0;
            }

            int row, col;
            if (vp && (rowoffset || coloffset)) {
                row = e->e.v.vf & FIX_ROW ? vp->row : vp->row + rowoffset;
                col = e->e.v.vf & FIX_COL ? vp->col : vp->col + coloffset;
                checkbounds(sh, &row, &col);
                vp = *ATBL(sh_vp, sh_vp->tbl, row, col);
            }


            if (!vp || vp->flags & is_deleted) {
                //if (vp != NULL && getVertex(graph, vp, 0) != NULL) destroy_vertex(vp);

                // commented for #538 21/04/21
                //e->op = REF_;
                //e->e.o.left = NULL;
                //e->e.o.right = NULL;

                //CELLREF propagates
                //cellerror = CELLREF;

                return (double) 0;
            }

            // here we store the dependences in a graph
            if (ent && vp) {
                vertexT * v_ent = getVertex(graph, sh, lookat(sh, ent->row, ent->col), 0);
                vertexT * v_vp = getVertex(graph, sh_vp, lookat(sh_vp, vp->row, vp->col), 0);
                if (! GraphEdgeExists(v_ent, v_vp)) {
                    if (v_ent != NULL && v_vp != NULL) {
                        markAllVerticesNotVisited(0);
                        if (GraphIsReachable(v_ent, v_vp, 1)) {
                            sc_error("Circular reference in eval (cell %s%d)", coltoa(vp->col), vp->row);
                            circular_error = 1;
                            // the formula is kept. moving cells can cause this, and that can be undone
                            cellerror = CELLERROR;
                            return (double) 0;
                        }
                    }
                    GraphAddEdge( getVertex(graph, sh, lookat(sh, ent->row, ent->col), 1), getVertex(graph, sh_vp, lookat(sh_vp, vp->row, vp->col), 1) ) ;
                }
            }

            if (vp->cellerror) {
                // @ref propagates
                cellerror = vp->cellerror == CELLREF ? CELLREF : CELLINVALID;
            }

            if (vp->cellerror == CELLERROR) {
                return (double) 0;
            }

            return (vp->v);
            }
    case SUM:
    case PROD:
    case AVG:
    case COUNT:
    case STDDEV:
    case MAX:
    case MIN:
    case INDEX:
    case LOOKUP:
    case HLOOKUP:
    case VLOOKUP: {
        int r, c, row, col;
        int maxr, maxc;
        int minr, minc;
        // Send range limits to eval if expressions and add to graph
        if(e->e.o.left->e.r.right.expr == NULL){
            maxr = e->e.o.left->e.r.right.vp->row;
            maxc = e->e.o.left->e.r.right.vp->col;
        }else {
            maxr = eval(sh,ent,e->e.o.left->e.r.right.expr->e.o.left,rebuild_graph);
            maxc = eval(sh,ent,e->e.o.left->e.r.right.expr->e.o.right,rebuild_graph);
            // find the address of the cell with an expression defining a range limit and add it
            // to the graph if it exits.  Should probably have some intermediate variables for
            // readability.
            if(e->e.o.left->e.r.right.expr->e.o.left->e.v.vp != NULL)
                GraphAddEdge(getVertex(graph, sh, lookat(sh, ent->row, ent->col), 1),
                        // digging deep to get the row/col of the cell we depend on
                        getVertex(graph, sh, lookat(sh, e->e.o.left->e.r.right.expr->e.o.left->e.v.vp->row, e->e.o.left->e.r.right.expr->e.o.left->e.v.vp->row), 1));
            if(e->e.o.left->e.r.right.expr->e.o.right->e.v.vp != NULL)
                GraphAddEdge(getVertex(graph, sh, lookat(sh, ent->row, ent->col), 1),
                        getVertex(graph, sh, lookat(sh, e->e.o.left->e.r.right.expr->e.o.left->e.v.vp->row, e->e.o.left->e.r.right.expr->e.o.right->e.v.vp->row), 1));
        }
        if(e->e.o.left->e.r.left.expr == NULL){
            minr = e->e.o.left->e.r.left.vp->row;
            minc = e->e.o.left->e.r.left.vp->col;
        }else {
            minr = eval(sh,ent,e->e.o.left->e.r.left.expr->e.o.left,rebuild_graph);
            minc = eval(sh,ent,e->e.o.left->e.r.left.expr->e.o.right,rebuild_graph);
            if(e->e.o.left->e.r.left.expr->e.o.left->e.v.vp != NULL)
                GraphAddEdge(getVertex(graph, sh, lookat(sh, ent->row, ent->col), 1),
                        getVertex(graph, sh, lookat(sh, e->e.o.left->e.r.left.expr->e.o.left->e.v.vp->row, e->e.o.left->e.r.left.expr->e.o.left->e.v.vp->row), 1));
            if(e->e.o.left->e.r.left.expr->e.o.right->e.v.vp != NULL)
                GraphAddEdge(getVertex(graph, sh, lookat(sh, ent->row, ent->col), 1),
                        getVertex(graph, sh, lookat(sh, e->e.o.left->e.r.left.expr->e.o.right->e.v.vp->row, e->e.o.left->e.r.left.expr->e.o.right->e.v.vp->row), 1));
        }
        //  same as above but rebuilds the whole graph every time
        //maxr = e->e.o.left->e.r.right.expr == NULL ? e->e.o.left->e.r.right.vp->row : eval(sh,ent,e->e.o.left->e.r.right.expr->e.o.left,1);
        //maxc = e->e.o.left->e.r.right.expr == NULL ? e->e.o.left->e.r.right.vp->col : eval(sh,ent,e->e.o.left->e.r.right.expr->e.o.right,1);
        //minr = e->e.o.left->e.r.left.expr  == NULL ? e->e.o.left->e.r.left.vp->row  : eval(sh,ent,e->e.o.left->e.r.left.expr->e.o.left,1);
        //minc = e->e.o.left->e.r.left.expr  == NULL ? e->e.o.left->e.r.left.vp->col  : eval(sh,ent,e->e.o.left->e.r.left.expr->e.o.right,1);
        //
        if (minr>maxr) r = maxr, maxr = minr, minr = r;
        if (minc>maxc) c = maxc, maxc = minc, minc = c;

        struct sheet * range_sh = e->e.o.left->e.r.left.sheet ? e->e.o.left->e.r.left.sheet : sh;
        // the edges to the cells of the range are added just when the graph is being built, as checking all of
        // them takes long in big ranges. but if a limit is an expression, the range could change in each evaluation,
        // and if it is part of a condition, like the one of @if, it might not have been used until now
        int add_edges = e->e.o.left->e.r.left.expr != NULL || e->e.o.left->e.r.right.expr != NULL;
        if (! range_in_graph(sh, ent, e, rebuild_graph)) add_edges = 1;
        for (row=minr; ent != NULL && row <= maxr; row++) {
            for (col=minc; col <= maxc; col++) {
                if (range_sh == sh && ent->row == row && ent->col == col) {
                    sc_error("Circular reference in eval (cell %s%d)", coltoa(col), row);
                    circular_error = 1;
                    cellerror = CELLERROR;
                    return (double) 0;
                }
                if (add_edges)
                    GraphAddEdge(getVertex(graph, sh, lookat(sh, ent->row, ent->col), 1), getVertex(graph, range_sh, lookat(range_sh, row, col), 1));
            }
        }

        switch (e->op) {

            case LOOKUP:
                return dolookup(sh, ent, range_sh, e->e.o.right, minr, minc, maxr, maxc, 1, minc==maxc, rebuild_graph);
            case HLOOKUP:
                return dolookup(sh, ent, range_sh, e->e.o.right->e.o.left, minr,minc,maxr,maxc,
                         (int) eval(sh, ent, e->e.o.right->e.o.right, rebuild_graph), 0, rebuild_graph);
            case VLOOKUP:
                return dolookup(sh, ent, range_sh, e->e.o.right->e.o.left, minr,minc,maxr,maxc,
                         (int) eval(sh, ent, e->e.o.right->e.o.right, rebuild_graph), 1, rebuild_graph);
            case INDEX:
                return doindex(sh, ent, range_sh, minr, minc, maxr, maxc, e->e.o.right, rebuild_graph);
            case SUM:
                return dosum(range_sh, minr, minc, maxr, maxc, e->e.o.right);
            case PROD:
                return doprod(range_sh, minr, minc, maxr, maxc, e->e.o.right);
            case AVG:
                return doavg(range_sh, minr, minc, maxr, maxc, e->e.o.right);
            case COUNT:
                return docount(range_sh, minr, minc, maxr, maxc, e->e.o.right);
            case STDDEV:
                return dostddev(range_sh, minr, minc, maxr, maxc, e->e.o.right);
            case MAX:
                return domax(range_sh, minr, minc, maxr, maxc, e->e.o.right);
            case MIN:
                return domin(range_sh, minr, minc, maxr, maxc, e->e.o.right);
        }
    }
    case REDUCE | 'R':
    case REDUCE | 'C':
        {    int r, c;
        int maxr, maxc;
        int minr, minc;
        if (ent && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
        maxr = e->e.r.right.vp->row;
        maxc = e->e.r.right.vp->col;
        minr = e->e.r.left.vp->row;
        minc = e->e.r.left.vp->col;
        if (minr>maxr) r = maxr, maxr = minr, minr = r;
        if (minc>maxc) c = maxc, maxc = minc, minc = c;
            switch (e->op) {
                 case REDUCE | 'R': return (maxr - minr + 1);
                 case REDUCE | 'C': return (maxc - minc + 1);
        }
        }
    case ABS:    return (fn1_eval( fabs, eval(sh, ent, e->e.o.left, rebuild_graph)));

    case FROW:
                 eval(sh, ent, e->e.o.left, rebuild_graph);
                 return (dorow(e->e.o.left));
    case FCOL:
                 eval(sh, ent, e->e.o.left, rebuild_graph);
                 return (docol(e->e.o.left));
    case ACOS:   return (fn1_eval( acos, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case ASIN:   return (fn1_eval( asin, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case ATAN:   return (fn1_eval( atan, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case ATAN2:  return (fn2_eval( atan2, eval(sh, ent, e->e.o.left, rebuild_graph), eval(sh, ent, e->e.o.right, rebuild_graph)));
    case CEIL:   return (fn1_eval( ceil, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case COS:    return (fn1_eval( cos, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case EXP:    return (fn1_eval( exp, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case FABS:   return (fn1_eval( fabs, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case FLOOR:  return (fn1_eval( floor, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case HYPOT:  return (fn2_eval( hypot, eval(sh, ent, e->e.o.left, rebuild_graph), eval(sh, ent, e->e.o.right, rebuild_graph)));
    case LOG:    return (fn1_eval( log, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case LOG10:  return (fn1_eval( log10, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case POW:    return (fn2_eval( pow, eval(sh, ent, e->e.o.left, rebuild_graph), eval(sh, ent, e->e.o.right, rebuild_graph)));
    case SIN:    return (fn1_eval( sin, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case SQRT:   return (fn1_eval( sqrt, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case TAN:    return (fn1_eval( tan, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case DTR:    return (dtr(eval(sh, ent, e->e.o.left, rebuild_graph)));
    case RTD:    return (rtd(eval(sh, ent, e->e.o.left, rebuild_graph)));
    case RND:
        if (rndtoeven)
            return rint(eval(sh, ent, e->e.o.left, rebuild_graph));
        else {
            double temp = eval(sh, ent, e->e.o.left, rebuild_graph);
            return (temp - floor(temp) < 0.5 ? floor(temp) : ceil(temp));
        }
    case ROUND:
        {
        int precision = (int) eval(sh, ent, e->e.o.right, rebuild_graph);
        double scale = 1;
        if (0 < precision)
            do scale *= 10; while (0 < --precision);
        else if (precision < 0)
            do scale /= 10; while (++precision < 0);

        if (rndtoeven)
            return (rint(eval(sh, ent, e->e.o.left, rebuild_graph) * scale) / scale);
        else {
            double temp = eval(sh, ent, e->e.o.left, rebuild_graph);
            temp *= scale;
            /* xxx */
            /*
            temp = (temp > 0.0 ? floor(temp + 0.5) : ceil(temp - 0.5));
            */
            temp = ((temp - floor(temp)) < 0.5 ?
                floor(temp) : ceil(temp));
            return (temp / scale);
        }
        }
    case FV:
    case PV:
    case PMT:    return (finfunc(e->op, eval(sh, ent, e->e.o.left, rebuild_graph), eval(sh, ent, e->e.o.right->e.o.left, rebuild_graph), eval(sh, ent, e->e.o.right->e.o.right, rebuild_graph)));
    case HOUR:   return (dotime(HOUR, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case MINUTE: return (dotime(MINUTE, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case SECOND: return (dotime(SECOND, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case MONTH:  return (dotime(MONTH, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case DAY:    return (dotime(DAY, eval(sh, ent, e->e.o.left, rebuild_graph)));
    case YEAR:   return (dotime(YEAR, eval(sh, ent, e->e.o.left, rebuild_graph)));

    case NOW:
                 if (rebuild_graph && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return (dotime(NOW, (double) 0.0));

    case DTS:    return (dodts((int) eval(sh, ent, e->e.o.left, rebuild_graph),
                    (int)eval(sh, ent, e->e.o.right->e.o.left, rebuild_graph),
                    (int)eval(sh, ent, e->e.o.right->e.o.right, rebuild_graph)));
    case TTS:    return (dotts((int) eval(sh, ent, e->e.o.left, rebuild_graph),
                    (int)eval(sh, ent, e->e.o.right->e.o.left, rebuild_graph),
                    (int)eval(sh, ent, e->e.o.right->e.o.right, rebuild_graph)));

    case EVALUATE:
                 if (ent && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return doevaluate(seval(sh, ent, e->e.o.left, rebuild_graph));

    case STON:
                 if (ent && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return (doston(seval(sh, ent, e->e.o.left, rebuild_graph)));

    case ASCII:  return (doascii(seval(sh, ent, e->e.o.left, rebuild_graph)));

    case SLEN:
                 if (ent && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return (doslen(seval(sh, ent, e->e.o.left, rebuild_graph)));

    case EQS:    return (doeqs(seval(sh, ent, e->e.o.right, rebuild_graph), seval(sh, ent, e->e.o.left, rebuild_graph)));

    case LMAX:   return dolmax(sh, ent, e);

    case LMIN:   return dolmin(sh, ent, e);

    case NVAL:
                 return donval(cell_by_name(sh, ent, e, rebuild_graph));

    case MYROW:
                 // if @myrow is called before EvallJustOneVertex
                 // (this might happen during startup when loading file)
                 // gmyrow does not happen to have valid value. handle that.
                 if (ent && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return (gmyrow == -1 ? (ent ? ent->row + rowoffset : (double) sh->currow + rowoffset) : (double) (gmyrow + rowoffset));

    case MYCOL:
                 // if @mycol is called before EvallJustOneVertex
                 // (this might happen during startup when loading file)
                 // gmycol does not happen to have valid value. handle that.
                 if (ent && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return (gmycol == -1 ? (ent ? ent->col + coloffset : (double) sh->curcol + coloffset) : (double) (gmycol + coloffset));

    case COLORIZE:
                 if (ent && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 struct sheet * range_sh = e->e.o.left->e.r.left.sheet ? e->e.o.left->e.r.left.sheet : sh;
                 int ra = e->e.o.left->e.r.left.vp->row;
                 int ca = e->e.o.left->e.r.left.vp->col;
                 int rb = e->e.o.left->e.r.right.vp->row;
                 int cb = e->e.o.left->e.r.right.vp->col;
                 if (e->e.o.right->op != O_SCONST || e->e.o.right->e.s == NULL ||
                         get(get_d_colors_param(), e->e.o.right->e.s) == NULL) {
                      sc_error("Invalid color name");
                      return ((double) 0);
                  }

                 int color = atoi(get(get_d_colors_param(), e->e.o.right->e.s));
                 if (get_key_name(get_d_colors_param(), ucolors[color].fg) == NULL ||
                         get_key_name(get_d_colors_param(), ucolors[color].bg) == NULL) {
                     sc_error("Invalid color name");
                     return ((double) 0);
                 }

                 char strtmc[BUFFERSIZE];
                 strtmc[0]='\0';
                 sprintf(strtmc, "fg=%s bg=%s",
                         get_key_name(get_d_colors_param(), ucolors[color].fg),
                         get_key_name(get_d_colors_param(), ucolors[color].bg));

                 int reallyloading = session->cur_doc->loading;
                 session->cur_doc->loading=1; // TO PREVENT UNDO REDO HERE
                 color_cell(range_sh, ra, ca, rb, cb, strtmc);
                 session->cur_doc->loading=reallyloading;

                 return ((double) 0);

    case LASTROW:
                 if (ent && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return ((double) sh->maxrow);

    case LASTCOL:
                 if (ent && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return ((double) sh->maxcol);

    case ERR_:
                 cellerror = CELLERROR;
                 if (ent && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return ((double) 0);

    case REF_:
                 cellerror = CELLREF;
                 if (ent && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return ((double) 0);

    case PI_:
                 if (ent && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return ((double) M_PI);

    case BLACK:  return ((double) COLOR_BLACK);
    case RED:    return ((double) COLOR_RED);
    case GREEN:  return ((double) COLOR_GREEN);
    case YELLOW: return ((double) COLOR_YELLOW);
    case BLUE:   return ((double) COLOR_BLUE);
    case MAGENTA: return ((double) COLOR_MAGENTA);
    case CYAN:   return ((double) COLOR_CYAN);
    case WHITE:  return ((double) COLOR_WHITE);
    case DEFAULT_COLOR: return ((double) DEFAULT_COLOR);
    case FACT:
        {
            double total = eval(sh, ent, e->e.o.left, rebuild_graph);
            int i;
            for (i = eval(sh, ent, e->e.o.left, rebuild_graph) - 1; i > 0; i--) {
                total *= i;
            }
            return total > 0 ? total : 1;
        }
    default:    if (show_eval_errors()) sc_error ("Illegal numeric expression");
                exprerr = 1;
    }
    cellerror = CELLERROR;
    return ((double) 0.0);
}


static int has_lua = 0; // set by seval() if the formula has a @lua. see slet()

/**
 * \brief seval()
 * \param[in] ent
 * \param[in] se
 * \return char *
 */
char * seval(struct sheet * sh, struct ent * ent, struct enode * se, int rebuild_graph) {
    if (rebuild_graph && ent == NULL) {
      sc_error("Cannot rebuild graph with NULL ent");
    }
    struct sheet * sh_vp = sh;
    if (se == (struct enode *) 0) return (char *) 0;

    char * p;

    switch (se->op) {
    case O_SCONST:
            p = scxmalloc( (size_t) (strlen(se->e.s) + 1));
            (void) strcpy(p, se->e.s);

            if (rebuild_graph && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
            return (p);

    case O_VAR:
            {
            struct ent * vp = se->e.v.vp;
            sh_vp = se->e.v.sheet;
            if (sh_vp == NULL) sh_vp = sh;

            if (ent && vp && vp->row == ent->row && vp->col == ent->col && sh_vp == sh) {
                sc_error("Circular reference in seval");
                cellerror = CELLERROR;
                return (NULL);
            }

            int row, col;
            if (vp && (rowoffset || coloffset)) {
                row = se->e.v.vf & FIX_ROW ? vp->row : vp->row + rowoffset;
                col = se->e.v.vf & FIX_COL ? vp->col : vp->col + coloffset;
                checkbounds(sh, &row, &col);
                vp = *ATBL(sh, sh->tbl, row, col);
            }
            // here we store the cell dependences in a graph
            // this is also done if the cell has no text yet: it can have it later, for instance when loading a file
            // if the formula is already in the graph, this could be a cell that was not used until now: @if(A0>5,"a",B0)
            if (ent && vp && !(vp->flags & is_deleted) && (rebuild_graph || (ent->expr && getVertex(graph, sh, ent, 0) != NULL))) {
                GraphAddEdge(getVertex(graph, sh, lookat(sh, ent->row, ent->col), 1), getVertex(graph, sh_vp, lookat(sh_vp, vp->row, vp->col), 1) ) ;
            }
            // the text has the same error as the cells it uses
            if (vp && vp->cellerror) cellerror = vp->cellerror == CELLREF ? CELLREF : CELLINVALID;

            if ( !vp || !vp->label)
                return (NULL);
            p = scxmalloc( (size_t) (strlen(vp->label) + 1));
            (void) strcpy(p, vp->label);
            return (p);
    }

    case '#':
            return (docat(seval(sh, ent, se->e.o.left, rebuild_graph), seval(sh, ent, se->e.o.right, rebuild_graph)));

    case 'f':
             {
             int rtmp = rowoffset;
             int ctmp = coloffset;
             char *ret;
             rowoffset = coloffset = 0;
             ret = seval(sh, ent, se->e.o.left, rebuild_graph);
             rowoffset = rtmp;
             coloffset = ctmp;
             return (ret);
             }

    case 'F':    return (seval(sh, ent, se->e.o.left, rebuild_graph));

    case IF:

    case '?':    return (eval(sh, ent, se->e.o.left, rebuild_graph) ? seval(sh, ent, se->e.o.right->e.o.left, rebuild_graph) : seval(sh, ent, se->e.o.right->e.o.right, rebuild_graph));

    case DATE:   return (dodate(eval(sh, ent, se->e.o.left, rebuild_graph), seval(sh, ent, se->e.o.right, rebuild_graph)));

    case FMT:    return (dofmt(seval(sh, ent, se->e.o.left, rebuild_graph), eval(sh, ent, se->e.o.right, rebuild_graph)));

    case UPPER:  return (docase(UPPER, seval(sh, ent, se->e.o.left, rebuild_graph)));

    case LOWER:  return (docase(LOWER, seval(sh, ent, se->e.o.left, rebuild_graph)));

    case SET8BIT:  return (docase(SET8BIT, seval(sh, ent, se->e.o.left, rebuild_graph)));

    case CAPITAL:
                 if (rebuild_graph && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return (docapital(seval(sh, ent, se->e.o.left, rebuild_graph)));

    case STINDEX: {
        int r, c, row, col;
        int maxr, maxc;
        int minr, minc;
        maxr = se->e.o.left->e.r.right.vp->row;
        maxc = se->e.o.left->e.r.right.vp->col;
        minr = se->e.o.left->e.r.left.vp->row;
        minc = se->e.o.left->e.r.left.vp->col;
        if (minr>maxr) r = maxr, maxr = minr, minr = r;
        if (minc>maxc) c = maxc, maxc = minc, minc = c;

        // the range could be in other sheet
        struct sheet * range_sh = se->e.o.left->e.r.left.sheet ? se->e.o.left->e.r.left.sheet : sh;
        int add_edges = ! range_in_graph(sh, ent, se, rebuild_graph);
        for (row=minr; ent != NULL && row <= maxr; row++) {
            for (col=minc; col <= maxc; col++) {
                if (range_sh == sh && ent->row == row && ent->col == col) {
                    sc_error("Circular reference in seval (cell %s%d)", coltoa(col), row);
                    cellerror = CELLERROR;
                    return (NULL);
                }
                if (add_edges)
                    GraphAddEdge(getVertex(graph, sh, lookat(sh, ent->row, ent->col), 1), getVertex(graph, range_sh, lookat(range_sh, row, col), 1));
            }
        }
        return dostindex(sh, ent, range_sh, minr, minc, maxr, maxc, se->e.o.right, rebuild_graph);
    }
    case EXT:
             if (rebuild_graph && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
             return (doext(sh, ent, se));

#ifdef XLUA
    case LUA:
         ;
         // add to depgraph ONLY if second parameter to @lua is 1
         int dg_store = eval(sh, ent, se->e.o.right, rebuild_graph);
         if (rebuild_graph && dg_store && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);

         if (rebuild_graph) has_lua = 1;
         // it is evaluated just to know what it depends on, or it was already run. the last result is used
         if (hold_external || (ent != NULL && ent == external_done))
             return se->e.o.s ? strcpy(scxmalloc(strlen(se->e.o.s) + 1), se->e.o.s) : NULL;
         if (! get_conf_int("exec_lua")) {
             sc_info("Execution of LUA scripts disabled");
             return NULL;
         }
         return (doLUA(sh, ent, se, dg_store));
#endif

    case REF_:
                 cellerror = CELLREF;
                 if (rebuild_graph && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return NULL;

    case SVAL:
                 return dosval(cell_by_name(sh, ent, se, rebuild_graph));

    case REPLACE:
                 if (rebuild_graph && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return (doreplace(seval(sh, ent, se->e.o.left, rebuild_graph),
                          seval(sh, ent, se->e.o.right->e.o.left, rebuild_graph),
                          seval(sh, ent, se->e.o.right->e.o.right, rebuild_graph)));

    case SUBSTR:
                 if (rebuild_graph && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return (dosubstr(seval(sh, ent, se->e.o.left, rebuild_graph),
                (int) eval(sh, ent, se->e.o.right->e.o.left, rebuild_graph) - 1,
                (int) eval(sh, ent, se->e.o.right->e.o.right, rebuild_graph) - 1));

    case COLTOA:
                 if (rebuild_graph && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
                 return (strcpy(scxmalloc( (size_t) 10), coltoa((int) eval(sh, ent, se->e.o.left, rebuild_graph))));

    case CHR:
             if (rebuild_graph && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
             return (dochr(eval(sh, ent, se->e.o.left, rebuild_graph)));

    case SEVALUATE:
             if (rebuild_graph && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
             return dosevaluate(seval(sh, ent, se->e.o.left, rebuild_graph));

    case FILENAME: {
             char * curfile = session->cur_doc->name;
             if (rebuild_graph && getVertex(graph, sh, ent, 0) == NULL) GraphAddVertex(graph, sh, ent);
             int n = eval(sh, ent, se->e.o.left, rebuild_graph);
             if (curfile == NULL) return curfile;
             char *s = strrchr(curfile, '/');
             if (n || s++ == NULL) s = curfile;
             p = scxmalloc( (size_t) (strlen(s) + 1));
             (void) strcpy(p, s);
             return (p);
    }
    default:
             if (show_eval_errors()) sc_error("Illegal string expression");
             exprerr = 2;
             return (NULL);
    }
}


/**
 * \brief getent()
 *
 * \details Given a string representing a column name and a value which
 * is a row number, return a pointer to the selected cell's entry.
 * if alloc == 0 and no cell is alloc, return NULL.
 * Use only the integer part of the column number. Always
 * free the string
 *
 * \param[in] struct sheet * sh
 * \param[in] colstr
 * \param[in] rwodoub
 *
 * \return struct ent *
 */
struct ent * getent(struct sheet * sh, char * colstr, double rowdoub, int alloc) {
    int collen;                         /* length of string */
    int row, col;                       /* integer values   */
    struct ent *p = (struct ent *) 0;   /* selected entry   */

    if (!colstr) {
        cellerror = CELLERROR;
        return ((struct ent *) 0);
    }
    collen = strlen(colstr);
    col = atocol(colstr, collen);
    row = (int) floor(rowdoub);

    if (row >= 0
        && (row < sh->maxrows)                      /* in range */
        && (collen <= 2)                        /* not too long */
        && (col >= 0)
        && (col < sh->maxcols)) {                   /* in range */
            if (alloc) p = lookat(sh, row, col);
            else p = *ATBL(sh, sh->tbl, row, col);
            if ((p != NULL) && p->cellerror) cellerror = p->cellerror == CELLREF ? CELLREF : CELLINVALID;
    }
    scxfree(colstr);
    return (p);
}


/*
 * \brief eval_fpe()
 * \return none
 */
void eval_fpe(int signum) { /* Trap for FPE errors in eval */
#if defined(i386)
    sc_debug("eval_fpe i386");
    asm("    fnclex");
    asm("    fwait");
#else
 #ifdef IEEE_MATH
    (void)fpsetsticky((fp_except)0);    /* Clear exception */
 #endif /* IEEE_MATH */
#endif
    /* re-establish signal handler for next time */
    (void) signal(SIGFPE, eval_fpe);
    longjmp(fpe_save, 1);
}

/**
 * \brief fn1_eval()
 * \param[in] fn
 * \param[in] arg
 * \return double
 */
double fn1_eval(double (*fn)(double), double arg) {
    double res;
    errno = 0;
    res = (*fn) (arg);
    if (errno) cellerror = CELLERROR;

    return res;
}


/**
 * \brief fn2_eval()
 * \param[in] fn
 * \param[in] arg1
 * \param[in] arg2
 * \return double
 */
double fn2_eval(double (*fn)(double, double), double arg1, double arg2) {
    double res;
    errno = 0;
    res = (*fn) (arg1, arg2);
    if (errno) cellerror = CELLERROR;
    return res;
}


/**
 * \brief new()
 * \param[in] op
 * \param[in] a1
 * \param[in] a2
 * \return struct enode *
 */
struct enode * new(int op, struct enode * a1, struct enode * a2) {
    struct enode * p;
    //if (freeenodes) {
    //     p = freeenodes;
    //    freeenodes = p->e.o.left;
    //} else
    p = (struct enode *) scxmalloc( (size_t) sizeof(struct enode));
    p->edges_id = 0;
    p->e.r.left.vp = NULL;    // important to initialize
    p->e.r.left.expr = NULL;  // important to initialize
    p->e.r.right.vp = NULL;   // important to initialize
    p->e.r.right.expr = NULL; // important to initialize
    p->e.r.left.sheet = NULL; // important to initialize
    p->e.r.right.sheet = NULL;// important to initialize
    p->op = op;
    p->e.o.left = a1;
    p->e.o.right = a2;
    p->e.o.s = NULL;
    return p;
}


/**
 * \brief new_var()
 * \param[in] op
 * \param[in] a1
 * \return struct enotde *
 */
struct enode * new_var(int op, struct ent_ptr a1) {
    struct enode * p;
    //if (freeenodes) {
    //    p = freeenodes;
    //    freeenodes = p->e.o.left;
    //} else
    p = (struct enode *) scxmalloc( (size_t) sizeof(struct enode));
    p->edges_id = 0;
    p->e.r.left.vp = NULL;    // important to initialize
    p->e.r.left.expr = NULL;  // important to initialize
    p->e.r.right.vp = NULL;   // important to initialize
    p->e.r.right.expr = NULL; // important to initialize
    p->e.r.left.sheet = NULL; // important to initialize
    p->e.r.right.sheet = NULL;// important to initialize
    p->op = op;
    p->e.v = a1; // ref to cell needed for this expr
    return p;
}


/**
 * \brief new_range()
 * \param[in] op
 * \param[in] a1
 *
 * \return none
 */
struct enode * new_range(int op, struct range_s a1) {
    struct enode * p;
    //if (freeenodes)
    //{   p = freeenodes;
    //    freeenodes = p->e.o.left;
    //}
    //else
    p = (struct enode *) scxmalloc( (size_t) sizeof(struct enode));
    p->edges_id = 0;
    p->e.r.left.vp = NULL;    // important to initialize
    p->e.r.left.expr = NULL;  // important to initialize
    p->e.r.right.vp = NULL;   // important to initialize
    p->e.r.right.expr = NULL; // important to initialize
    p->e.r.left.sheet = NULL; // important to initialize
    p->e.r.right.sheet = NULL;// important to initialize
    p->op = op;
    p->e.r = a1;
    return p;
}


/**
 * \brief new_const()
 * \param[in] op
 * \param[in] a1
 * \return struct enotde *
 */
struct enode * new_const(int op, double a1) {
    struct enode * p;
    //if (freeenodes) {    /* reuse an already free'd enode */
    //    p = freeenodes;
    //    freeenodes = p->e.o.left;
    //} else
    p = (struct enode *) scxmalloc( (size_t) sizeof(struct enode));
    p->edges_id = 0;
    p->e.r.left.vp = NULL;    // important to initialize
    p->e.r.left.expr = NULL;  // important to initialize
    p->e.r.right.vp = NULL;   // important to initialize
    p->e.r.right.expr = NULL; // important to initialize
    p->e.r.left.sheet = NULL; // important to initialize
    p->e.r.right.sheet = NULL;// important to initialize
    p->op = op;
    p->e.k = a1;
    return p;
}


/**
 * \brief new_str()
 * \param[in] s
 * \return struct enode *
 */
struct enode * new_str(char * s) {
    unescape_quotes(s);
    struct enode * p;
    //if (freeenodes) {    /* reuse an already free'd enode */
    //    p = freeenodes;
    //    freeenodes = p->e.o.left;
    //} else
    p = (struct enode *) scxmalloc( (size_t) sizeof(struct enode));
    p->edges_id = 0;
    p->e.r.left.vp = NULL;    // important to initialize
    p->e.r.left.expr = NULL;  // important to initialize
    p->e.r.right.vp = NULL;   // important to initialize
    p->e.r.right.expr = NULL; // important to initialize
    p->e.r.left.sheet = NULL; // important to initialize
    p->e.r.right.sheet = NULL;// important to initialize
    p->op = O_SCONST;
    p->e.s = s;
    return (p);
}


/**
 * \brief Goto subroutines
 * \return none
 */
void g_free() {
    switch (gs.g_type) {
        case G_STR:
        case G_NSTR:
            scxfree(gs.g_s);
            break;
        default:
            break;
    }
    gs.g_type = G_NONE;
    gs.errsearch = 0;
}


/**
 * \brief go_previous()
 * \return none
 */
void go_previous() {
    int num = 0;

    switch (gs.g_type) {
        case G_NONE:
            sc_error("Nothing to repeat");
            break;
        case G_NUM:
            num_search(gs.g_sheet, gs.g_n, gs.g_row, gs.g_col, gs.g_lastrow, gs.g_lastcol, gs.errsearch, 0);
            break;
        case G_STR:
            gs.g_type = G_NONE;    /* Don't free the string */
            str_search(gs.g_sheet, gs.g_s, gs.g_row, gs.g_col, gs.g_lastrow, gs.g_lastcol, num, 0);
            break;
        default:
            sc_error("go_previous: internal error");
    }
}


/**
 * \brief go_last()
 * \return none
 */
void go_last() {
    int num = 0;

    switch (gs.g_type) {
    case G_NONE:
        sc_error("Nothing to repeat");
        break;
    case G_NUM:
        num_search(gs.g_sheet, gs.g_n, gs.g_row, gs.g_col, gs.g_lastrow, gs.g_lastcol, gs.errsearch, 1);
        break;
    case G_CELL:
        moveto(gs.g_sheet, gs.g_row, gs.g_col, gs.g_lastrow, gs.g_lastcol, gs.strow, gs.stcol);
        break;
    case G_XSTR:
    case G_NSTR:
        num++;
    case G_STR:
        gs.g_type = G_NONE;    /* Don't free the string */
        str_search(gs.g_sheet, gs.g_s, gs.g_row, gs.g_col, gs.g_lastrow, gs.g_lastcol, num, 1);
        break;

    default:
        sc_error("go_last: internal error");
    }
}


/**
 * \brief Place the cursor on a given cell.
 * \details Place the cursor on a given cell. If cornerrow >= 0, place
 * the cell at row cornerrow and column cornercol in the upper corner
 * of the screen possible.
 * \param[in] struct sheet * sh
 * \param[in] row
 * \param[in] col
 * \param[in] lastrow_
 * \param[in] lastcol_
 * \param[in] cornerrow
 * \param[in] cornercol
 * \return none
 */
void moveto(struct sheet * sh, int row, int col, int lastrow_, int lastcol_, int cornerrow, int cornercol) {
    int i;
    sh->lastrow = sh->currow;
    sh->lastcol = sh->curcol;
    sh->currow = row;
    sh->curcol = col;
    g_free();
    gs.g_sheet = sh;
    gs.g_type = G_CELL;
    gs.g_row = sh->currow;
    gs.g_col = sh->curcol;
    gs.g_lastrow = lastrow_;
    gs.g_lastcol = lastcol_;
    if (cornerrow >= 0) {
        gs.stflag = 1;
    } else
        gs.stflag = 0;

    for (rowsinrange = 0, i = row; i <= lastrow_; i++) {
        if (sh->row_hidden[i]) {
            sc_info("Cell's row is hidden");
            continue;
        }
        rowsinrange++;
    }
    for (colsinrange = 0, i = col; i <= lastcol_; i++) {
        if (sh->col_hidden[i]) {
            colsinrange = 0;
            sc_info("Cell's col is hidden");
            continue;
        }
        colsinrange += sh->fwidth[i];
    }
    //if (loading) changed = 0;
}


/**
 * \brief num_search()
 *
 * \details 'goto' either a given number, 'error', or 'invalid' starting
 * at (currow, curcol).
 * \details flow = 1, look forward
 * \details flow = 0, look backwards
 *
 * \param[in] struct sheet * sh
 * \param[in] n
 * \param[in] firstrow
 * \param[in] firstcol
 * \param[in] lastrow_
 * \param[in] lastcol_
 * \param[in] errsearch
 * \param[in] flow
 *
 * \return none
 */
void num_search(struct sheet * sh, double n, int firstrow, int firstcol, int lastrow_, int lastcol_, int errsearch, int flow) {
    struct ent * p;
    int r, c;
    int endr, endc;

    //if (!loading) remember(0);
    g_free();
    gs.g_sheet = sh;
    gs.g_type = G_NUM;
    gs.g_n = n;
    gs.g_row = firstrow;
    gs.g_col = firstcol;
    gs.g_lastrow = lastrow_;
    gs.g_lastcol = lastcol_;
    gs.errsearch = errsearch;
    gs.g_flow = flow;
    if (sh->currow >= firstrow && sh->currow <= lastrow_ && sh->curcol >= firstcol && sh->curcol <= lastcol_) {
        endr = sh->currow;
        endc = sh->curcol;
    } else {
        endr = lastrow_;
        endc = lastcol_;
    }
    r = endr;
    c = endc;

    while (1) {
        if (flow) { // search forward
            if (c < lastcol_)
                c++;
            else {
                if (r < lastrow_) {
                    while (++r < lastrow_ && sh->row_hidden[r]) /* */;
                    c = firstcol;
                } else {
                    r = firstrow;
                    c = firstcol;
                }
            }
        } else { // search backwards
            if (c > firstcol)
                c--;
            else {
                if (r > firstrow) {
                    while (--r > firstrow && sh->row_hidden[r]) /* */;
                    c = lastcol_;
                } else {
                    r = lastrow_;
                    c = lastcol_;
                }
            }
        }

        p = *ATBL(sh, sh->tbl, r, c);
        if (! sh->col_hidden[c] && p && (p->flags & is_valid) && (errsearch || (p->v == n)) && (! errsearch || (p->cellerror == errsearch)))    /* CELLERROR vs CELLINVALID */
            break;
        if (r == endr && c == endc) {
            if (errsearch) {
                sc_error("no %s cell found", errsearch == CELLERROR ? "ERROR" : "INVALID");
            } else {
                sc_error("Number not found");
            }
            return;
        }
    }

    sh->lastrow = sh->currow;
    sh->lastcol = sh->curcol;
    sh->currow = r;
    sh->curcol = c;
    rowsinrange = 1;
    colsinrange = sh->fwidth[sh->curcol];
}


/**
 * \brief 'goto' a cell containing a matching string
 * \details 'goto' a cell containing a matching string.
 * \details flow = 1, look forward
 * \details flow = 0, look backwards
 * \param[in] struct sheet * sh
 * \param[in] s
 * \param[in] firstrow
 * \param[in] firstcol
 * \param[in] lastrow_
 * \param[in] lastcol_
 * \param[in] num
 * \param[in] flow
 * \return none
 */
void str_search(struct sheet * sh, char * s, int firstrow, int firstcol, int lastrow_, int lastcol_, int num, int flow) {
    struct ent * p;
    int r, c;
    int endr, endc;
    char * tmp;
    regex_t preg;
    int errcode;

    sc_info("");
    if (get_conf_int("ignorecase"))
        errcode = regcomp(&preg, s, REG_EXTENDED | REG_ICASE);
    else
        errcode = regcomp(&preg, s, REG_EXTENDED);

    if (errcode) {
        scxfree(s);
        tmp = scxmalloc((size_t)160);
        regerror(errcode, &preg, tmp, sizeof(tmp));
        sc_error(tmp);
        scxfree(tmp);
        return;
    }

    g_free();
    gs.g_sheet = sh;
    gs.g_type = G_STR + num;
    gs.g_s = s;
    gs.g_row = firstrow;
    gs.g_col = firstcol;
    gs.g_lastrow = lastrow_;
    gs.g_lastcol = lastcol_;
    gs.g_flow = flow;

    if (sh->currow >= firstrow && sh->currow <= lastrow_ && sh->curcol >= firstcol && sh->curcol <= lastcol_) {
        endr = sh->currow;
        endc = sh->curcol;
    } else {
        endr = lastrow_;
        endc = lastcol_;
    }
    r = endr;
    c = endc;

    while (1) {
        if (flow) { // search forward
            if (c < lastcol_)
                c++;
            else {
                if (r < lastrow_) {
                    while (++r < lastrow_ && sh->row_hidden[r]) /* */;
                    c = firstcol;
                } else {
                    r = endr;
                    c = endc;
                    break;
                }
            }
        } else { // search backwards
            if (c > firstcol)
                c--;
            else {
                if (r > firstrow) {
                    while (--r > firstrow && sh->row_hidden[r]) /* */;
                    c = lastcol_;
                } else {
                    r = endr;
                    c = endc;
                    break;
                }
            }
        }

        p = *ATBL(sh, sh->tbl, r, c);
        if (gs.g_type == G_NSTR) {
            *line = '\0';
            if (p) {
                if (p->cellerror)
                    sprintf(line, "%s", cell_error_name(p));
                else if (p->flags & is_valid) {
                    if (p->format) {
                        if (*(p->format) == ctl('d')) {
                            format_date(line, FBUFLEN, (p->format)+1, p->v);
                        } else
                            format(p->format, sh->precision[c], p->v, line, FBUFLEN);
                    } else
                        engformat(sh->realfmt[c], sh->fwidth[c], sh->precision[c], p->v, line, FBUFLEN);
                }
            }
        } else if (gs.g_type == G_XSTR) {
            *line = '\0';
            if (p && p->expr) {
                linelim = 0;
                decompile(p->expr, 0);    /* set line to expr */
                line[linelim] = '\0';
                if (*line == '?')
                    *line = '\0';
            }
        }
        if (! sh->col_hidden[c]) {
            if (gs.g_type == G_STR && p && p->label && regexec(&preg, p->label, 0, NULL, 0) == 0)
                break;
        } else            /* gs.g_type != G_STR */
        if (*line != '\0' && (regexec(&preg, line, 0, NULL, 0) == 0))
            break;
    }
    if (r == endr && c == endc) {
        sc_error("String not found");
        regfree(&preg);
        linelim = -1;
        return;
    }
    linelim = -1;
    sh->lastrow = sh->currow;
    sh->lastcol = sh->curcol;
    sh->currow = r;
    sh->curcol = c;
    rowsinrange = 1;
    colsinrange = sh->fwidth[sh->curcol];
    regfree(&preg);
}


/**
 * \brief Fill a range with constants
 * \param[in] struct sheet * sh
 * \param[in] v1
 * \param[in] v2
 * \param[in] start
 * \param[in] inc
 * \return none
 */
void fill(struct sheet * sh, struct ent * v1, struct ent * v2, double start, double inc) {
    int r, c;
    struct ent *n;
    int maxr, maxc;
    int minr, minc;

    maxr = v2->row;
    maxc = v2->col;
    minr = v1->row;
    minc = v1->col;
    if (minr>maxr) r = maxr, maxr = minr, minr = r;
    if (minc>maxc) c = maxc, maxc = minc, minc = c;
    checkbounds(sh, &maxr, &maxc);
    if (minr < 0) minr = 0;
    if (minc < 0) minc = 0;

#ifdef UNDO
    create_undo_action();
    copy_to_undostruct(sh, minr, minc, maxr, maxc, UNDO_DEL, IGNORE_DEPS, NULL);
#endif

    if (calc_order == BYROWS) {
        for (r = minr; r <= maxr; r++)
            for (c = minc; c <= maxc; c++) {
                n = lookat(sh, r, c);
                if (n->flags & is_locked) continue;
                if (n->expr) GraphRemoveEdges(sh, n); // it does not depend on other cells any more
                (void) clearent(n);
                n->v = start;
                start += inc;
                n->flags |= (is_changed | is_valid);
                n->flags &= ~(iscleared);
            }
    }
    else if (calc_order == BYCOLS) {
        for (c = minc; c <= maxc; c++)
            for (r = minr; r <= maxr; r++) {
                n = lookat(sh, r, c);
                if (n->flags & is_locked) continue;
                if (n->expr) GraphRemoveEdges(sh, n); // it does not depend on other cells any more
                (void) clearent(n);
                n->v = start;
                start += inc;
                n->flags |= (is_changed | is_valid);
                n->flags &= ~(iscleared);
            }
    }
    else {
        sc_error(" Internal error calc_order");
    }
    EvalRange(sh, minr, minc, maxr, maxc);
#ifdef UNDO
    copy_to_undostruct(sh, minr, minc, maxr, maxc, UNDO_ADD, IGNORE_DEPS, NULL);
    end_undo_action();
#endif
}


/**
 * \brief Lock a range of cells
 * \param[in] struct sheet * sh
 * \param[in] v1
 * \param[in] v2
 * \return none
 */
void lock_cells(struct sheet * sh, struct ent * v1, struct ent * v2) {
    int r, c;
    struct ent * n;
    int maxr, maxc;
    int minr, minc;

    maxr = v2->row;
    maxc = v2->col;
    minr = v1->row;
    minc = v1->col;
    if (minr>maxr) r = maxr, maxr = minr, minr = r;
    if (minc>maxc) c = maxc, maxc = minc, minc = c;
    checkbounds(sh, &maxr, &maxc);
    if (minr < 0) minr = 0;
    if (minc < 0) minc = 0;

#ifdef UNDO
    create_undo_action();
    copy_to_undostruct(sh, minr, minc, maxr, maxc, UNDO_DEL, IGNORE_DEPS, NULL);
#endif
    for (r = minr; r <= maxr; r++)
        for (c = minc; c <= maxc; c++) {
            n = lookat(sh, r, c);
            n->flags |= is_locked;
        }
#ifdef UNDO
    copy_to_undostruct(sh, minr, minc, maxr, maxc, UNDO_ADD, IGNORE_DEPS, NULL);
    end_undo_action();
#endif
    sc_info("Cells were locked");
}


/**
 * \brief Unlock a range of cells
 * \param[in] struct sheet * sh
 * \param[in] v1
 * \param[in] v2
 * \return none
 */
void unlock_cells(struct sheet * sh, struct ent * v1, struct ent * v2) {
    int r, c;
    struct ent * n;
    int maxr, maxc;
    int minr, minc;

    maxr = v2->row;
    maxc = v2->col;
    minr = v1->row;
    minc = v1->col;
    if (minr>maxr) r = maxr, maxr = minr, minr = r;
    if (minc>maxc) c = maxc, maxc = minc, minc = c;
    checkbounds(sh, &maxr, &maxc);
    if (minr < 0) minr = 0;
    if (minc < 0) minc = 0;

#ifdef UNDO
    create_undo_action();
    copy_to_undostruct(sh, minr, minc, maxr, maxc, UNDO_DEL, IGNORE_DEPS, NULL);
#endif
    for (r = minr; r <= maxr; r++)
        for (c = minc; c <= maxc; c++) {
            n = lookat(sh, r, c);
            n->flags &= ~is_locked;
        }
#ifdef UNDO
    copy_to_undostruct(sh, minr, minc, maxr, maxc, UNDO_ADD, IGNORE_DEPS, NULL);
    end_undo_action();
#endif
    sc_info("Cells were unlocked");
}


/**
 * \brief Check if a cell depends on itself, through other cells. If so, an error is shown
 * \details eval() does not check it when the other cell has an error
 * \param[in] sh
 * \param[in] v
 * \return 1 if so. 0 otherwise
 */
static int depends_on_itself(struct sheet * sh, struct ent * v) {
    vertexT * vertex = getVertex(graph, sh, v, 0);
    if (vertex == NULL) return 0;
    edgeT * e;
    markAllVerticesNotVisited(0);
    for (e = vertex->back_edges; e != NULL; e = e->next) {
        if (GraphIsReachable(e->connectsTo, vertex, 1)) {
            sc_error("Circular reference in eval (cell %s%d)", coltoa(v->col), v->row);
            return 1;
        }
    }
    return 0;
}


/**
 * \brief Set the numeric part of a cell
 * \param[in] v
 * \param[in] e
 * \return none
 */
void let(struct roman * roman, struct sheet * sh, struct ent * v, struct enode * e) {
    if (locked_cell(sh, v->row, v->col)) return;

    #ifdef XLUA
    if (! roman->loading) forget_missing_scripts();
    #endif

    #ifdef UNDO
    extern struct ent_ptr * deps;
    if (! roman->loading) {   /*also skipped during lua script execution */
        create_undo_action();
        // here we save in undostruct, all the ents that depends on the deleted one (before change)
        ents_that_depends_on_range(sh, v->row, v->col, v->row, v->col);
        copy_to_undostruct(sh, v->row, v->col, v->row, v->col, UNDO_DEL, HANDLE_DEPS, NULL);
    }
    #endif

    double val;
    unsigned isconstant = constant(e);
    exprerr = 0; // it could be set by the formula of other cell
    circular_error = 0;

    // forget what the previous formula depends on. a constant does not replace a string formula
    if (v->expr && ! (isconstant && v->flags & is_strexpr)) GraphRemoveEdges(sh, v);

    if (v->row == sh->currow && v->col == sh->curcol) cellassign = 1;

    if (roman->loading && ! isconstant)
        val = (double) 0.0;
    else {
        (void) signal(SIGFPE, eval_fpe);
        if (setjmp(fpe_save)) {
            sc_error("Floating point exception in cell %s", v_name(v->row, v->col));
            val = (double)0.0;
            cellerror = CELLERROR;
        } else {
            cellerror = CELLOK;
            val = eval(sh, v, e, 1); // JUST NUMERIC VALUE
        }
        if (v->cellerror != cellerror) {
            v->flags |= is_changed;
            roman->modflg++;
            v->cellerror = cellerror;
        }
        (void) signal(SIGFPE, exit_app);
        if (exprerr) {
            efree(e);
            if (v->expr) EvalJustOneVertex(sh, v, 1); // the previous formula remains
            #ifdef UNDO
            if (! roman->loading) dismiss_undo_item(NULL);
            #endif
            return;
        }
    }

    if (isconstant) {
        /* prescale input unless it has a decimal */
        if ( ! roman->loading && !decimal && (prescale < (double) 0.9999999))
            val *= prescale;
        decimal = FALSE;

        v->v = val;

        if ( !(v->flags & is_strexpr) ) {
            efree(v->expr);
            v->expr = (struct enode *) 0;
        }
        efree(e);
    } else if (! exprerr) {
        efree(v->expr);

        v->expr = e;
        v->flags &= ~is_strexpr;
        // ADDED - here we store the cell dependences in a graph
        if (! roman->loading) hold_external++; // it was already evaluated above
        if (roman->loading || cellerror != CELLERROR) eval(sh, v, e, 1);
        if (! roman->loading) hold_external--;
    }
    // a formula with an error is kept, as it can get a value when the cells that it needs change.
    // but not if it is a circular reference: #201
    if (! roman->loading && cellerror != CELLOK && (circular_error || depends_on_itself(sh, v))) {
        if (v->expr) efree(v->expr);
        v->expr = NULL;
        GraphRemoveEdges(sh, v);
    }
    if (v->cellerror == CELLOK || v->expr) v->flags |= ( is_changed | is_valid );
    roman->modflg++;
    if (( v->trigger  ) && ((v->trigger->flag & TRG_WRITE) == TRG_WRITE))
        do_trigger(v,TRG_WRITE);

    #ifdef UNDO
    if (! roman->loading) {
        // here we also save in undostruct, all the ents that depends on the deleted ones (after change)
        copy_to_undostruct(sh, v->row, v->col, v->row, v->col, UNDO_ADD, HANDLE_DEPS, NULL);
        if (deps != NULL) {
            free(deps);
            deps = NULL;
        }
        end_undo_action();
    }
    #endif

    return;
}


/**
 * \brief Read a date from a text, with a strptime format
 * \param[in] text
 * \param[in] fmt
 * \param[out] value
 * \return 1 if all the text is a valid date. 0 otherwise
 */
static int read_date(const char * text, const char * fmt, double * value) {
    struct tm tm;
    memset(&tm, 0, sizeof(struct tm));
    tm.tm_mday = 1; // in case the format has no day
    const char * end = strptime(text, fmt, &tm);
    if (end == NULL) return 0;
    while (*end == ' ') end++;
    if (*end != '\0') return 0;
    if (tm.tm_year < 1000 - 1900) return 0; // %Y accepts years of 1 to 3 digits

    // mktime accepts dates like Feb 30, and changes them. noon is used, so daylight saving time does not matter
    struct tm check = tm;
    check.tm_hour = 12;
    mktime(&check);
    if (check.tm_mday != tm.tm_mday || check.tm_mon != tm.tm_mon) return 0;

    *value = (double) mktime(&tm);
    return 1;
}


/**
 * \brief Read a date from a text. The year can have 2 or 4 digits, no matter which one of them the format has
 * \details If just %y were used, 2001 would be read as 2020, since it only takes two digits
 * \param[in] text
 * \param[in] fmt
 * \param[out] value
 * \return 1 if all the text is a valid date. 0 otherwise
 */
static int text_to_date(const char * text, const char * fmt, double * value) {
    int i, res = 0;
    char * f = scxmalloc(strlen(fmt) + 1);
    const char * year;
    for (year = "yY"; *year && ! res; year++) {
        strcpy(f, fmt);
        for (i = 0; f[i] != '\0'; i++) {
            if (f[i] != '%' || f[i+1] == '\0') continue;
            i++;
            // %-d is a day without a zero. when reading a date it is the same as %d
            if (f[i] == '-') memmove(f + i, f + i + 1, strlen(f + i));
            if (f[i] == 'y' || f[i] == 'Y') f[i] = *year;
        }
        res = read_date(text, f, value);
    }
    scxfree(f);
    return res;
}


/**
 * \brief Order of the day, the month and the year in a date format
 * \return 'y' if the year is the first one, 'd' if the day is before the month, 'm' if not. 0 if it is not known
 */
static char date_order(const char * fmt) {
    char first = 0;
    for (; *fmt != '\0'; fmt++) {
        if (*fmt != '%' || *++fmt == '\0') continue;
        if (*fmt == '-' && *++fmt == '\0') break;
        if (strchr("yYF", *fmt)) return first ? first : 'y';
        if (strchr("de", *fmt)) return first ? first : 'd';
        if (strchr("mbBhD", *fmt)) return 'm';
    }
    return first;
}


/**
 * \brief Check if the dates of a format cannot be confused with other ones: Dec 2022, 05 Dec 2022 or 12/2022
 * \param[in] fmt
 * \return 1 if it has a year and the name of the month, or a year and a month but not a day. 0 if not
 */
static int is_clear_format(const char * fmt) {
    int year = 0, month = 0, name = 0, day = 0;
    for (; *fmt != '\0'; fmt++) {
        if (*fmt != '%' || *++fmt == '\0') continue;
        if (*fmt == '-' && *++fmt == '\0') break;
        if (strchr("yY", *fmt)) year = 1;
        else if (*fmt == 'm') month = 1;
        else if (strchr("bBh", *fmt)) name = 1;
        else if (strchr("deDFxcj", *fmt)) day = 1;
    }
    return year && (name || (month && ! day));
}


/**
 * \brief Read a date that is not written as in the locale, but that cannot be confused
 * \param[in] text
 * \param[out] value
 * \param[out] fmt format to show it. It is just changed if the text has no day
 * \return 1 if it is a date. 0 otherwise
 */
static int clear_text_to_date(const char * text, double * value, const char ** fmt) {
    // the year needs 4 digits, if it is not after the day and the name of the month: Mar 20 could be a day
    static const char * formats[] = { "%Y-%m-%d", "%Y/%m/%d", "%d %b %Y", "%d %b %y", "%d-%b-%Y", "%d-%b-%y", "%b %d, %Y", "%b %d %Y" };
    size_t i;
    for (i = 0; i < sizeof(formats) / sizeof(formats[0]); i++)
        if (read_date(text, formats[i], value)) return 1;
    if (! read_date(text, "%b %Y", value)) return 0;
    *fmt = "%b %Y";
    return 1;
}


/**
 * \brief Read the date that was entered as a text in a cell that already has a date format
 * \details The D_FMT format of the locale is used. The one of the cell is used too, but just if they can not be
 * confused. If not, 08/09/2001 and 25/12/2001 could be read in a different way in the same column.
 * \param[in] text
 * \param[in] cell_fmt date format of the cell
 * \param[out] value
 * \param[out] fmt format of the locale, to show it if the text is not a date
 * \return 1 if it is a date. 0 otherwise
 */
static int entered_date(const char * text, const char * cell_fmt, double * value, const char ** fmt) {
    *fmt = cell_fmt;
#ifdef USELOCALE
    if (setlocale(LC_TIME, "") != NULL) *fmt = nl_langinfo(D_FMT);
#endif
    if (text_to_date(text, *fmt, value)) return 1;
    char order = date_order(cell_fmt);
    return (order == 'y' || (order && order == date_order(*fmt)) || is_clear_format(cell_fmt)) && text_to_date(text, cell_fmt, value);
}


#define RETURNS_TEXT   1
#define RETURNS_NUMBER 2

/**
 * \brief Check what a text formula can return, whatever the value of the cells is
 * \details seval() just evaluates one of the options of an \@if, so it can not be known from its result.
 * What each function needs as a text is checked too. A reference to a cell is taken as a text.
 * If a new text function is added to seval(), it has to be added here too.
 * \param[in] se
 * \return RETURNS_TEXT, RETURNS_NUMBER, or both if it depends on a condition
 */
static int text_formula_returns(struct enode * se) {
    if (se == NULL) return 0;

    switch (se->op) {
        case O_SCONST:
        case O_VAR:
        case STINDEX:
        case EXT:
#ifdef XLUA
        case LUA:
#endif
        case REF_:
        case COLTOA:
        case CHR:
        case FILENAME:
            return RETURNS_TEXT;

        case 'f':
        case 'F':
            return text_formula_returns(se->e.o.left);

        case IF:
        case '?':
            return text_formula_returns(se->e.o.right->e.o.left) | text_formula_returns(se->e.o.right->e.o.right);

        case '#':
            return RETURNS_TEXT | text_formula_returns(se->e.o.left) | text_formula_returns(se->e.o.right);

        case DATE:
            return RETURNS_TEXT | text_formula_returns(se->e.o.right);

        case FMT:
        case UPPER:
        case LOWER:
        case SET8BIT:
        case CAPITAL:
        case SVAL:
        case SUBSTR:
        case SEVALUATE:
            return RETURNS_TEXT | text_formula_returns(se->e.o.left);

        case REPLACE:
            return RETURNS_TEXT | text_formula_returns(se->e.o.left) |
                   text_formula_returns(se->e.o.right->e.o.left) | text_formula_returns(se->e.o.right->e.o.right);

        default:
            return RETURNS_NUMBER;
    }
}


/**
 * \brief slet()
 * \param[in] v
 * \param[in] se
 * \param[in] flushdir
 * \return none
 */
void slet(struct roman * roman, struct sheet * sh, struct ent * v, struct enode * se, int flushdir) {
    if (locked_cell(sh, v->row, v->col)) return;

    #ifdef XLUA
    if (! roman->loading) forget_missing_scripts();
    #endif

    #ifdef UNDO
    extern struct ent_ptr * deps;
    if (! roman->loading) {  /*also skipped during lua script execution */
        // here we save in undostruct, all the ents that depends on the deleted one (before change)
        ents_that_depends_on_range(sh, v->row, v->col, v->row, v->col);
        create_undo_action();
        copy_to_undostruct(sh, v->row, v->col, v->row, v->col, UNDO_DEL, HANDLE_DEPS, NULL);
        add_undo_row_format(v->row, 'R', sh->row_format[v->row]);
    }
    #endif
    // No debe borrarse el vertex. Ver comentario en LET
    //if (getVertex(graph, lookat(v->row, v->col), 0) != NULL) destroy_vertex(lookat(v->row, v->col));

    // forget what the previous formula depends on. a constant does not replace a numeric formula
    if (v->expr && (! constant(se) || v->flags & is_strexpr)) GraphRemoveEdges(sh, v);

    char * p;
    if (v->row == sh->currow && v->col == sh->curcol) cellassign = 1;
    exprerr = 0;
    int errors = error_count;
    int lines = 1;
    // if not rejected here, it would depend on the value of other cells, that might not be loaded yet
    int is_mixed = text_formula_returns(se) == (RETURNS_TEXT | RETURNS_NUMBER);

    (void) signal(SIGFPE, eval_fpe);
    if (is_mixed) {
        cellerror = v->cellerror;
        exprerr = 1;
        p = NULL;
    } else if (setjmp(fpe_save)) {
        sc_error ("Floating point exception in cell %s", v_name(v->row, v->col));
        cellerror = CELLERROR;
        p = "";
    } else if (v->flags & is_strexpr || v->expr) {
        cellerror = CELLOK;
        p = seval(sh, v, se, 1);
    } else {
        cellerror = CELLOK;
        p = seval(sh, v, se, 0);
    }
    if (v->cellerror != cellerror) {
        v->flags |= is_changed;
        roman->modflg++;
        v->cellerror = cellerror;
    }
    (void) signal(SIGFPE, exit_app);
    if (exprerr) {
        efree(se);
        if (v->expr) EvalJustOneVertex(sh, v, 1); // the previous formula remains
        if (is_mixed) sc_error("%s: formula not entered, as it could return a text or a number", v_name(v->row, v->col));
        else if (exprerr == 2) sc_error("The formula is numeric, and not a text. Enter it with '='");
        else sc_error("Error in the text formula");
#ifdef UNDO
        if (! roman->loading) { // nothing changed
            dismiss_undo_item(NULL);
            if (deps != NULL) free(deps);
            deps = NULL;
        }
#endif
        return;
    } else if (constant(se)) {
        // entering a text for changing a datetime value
        double date;
        const char * fmt;
        int is_date = 0;
        if (v->format && v->format[0] == 'd' && p != NULL && *p != '\0') {
            is_date = entered_date(p, &v->format[1], &date, &fmt);
            if (! is_date && ! roman->loading) {
                sc_error("%s: %.40s is not a date (%s). Nothing changed", v_name(v->row, v->col), p, fmt);
                scxfree(p);
                efree(se);
#ifdef UNDO
                dismiss_undo_item(NULL);
                if (deps != NULL) free(deps);
                deps = NULL;
#endif
                return;
            }
        }
        label(v, p, flushdir);

        if (p) lines = count_text_lines(p);
        if (p) scxfree(p);
        p = NULL;
        efree(se);
        if (v->flags & is_strexpr) {
            efree(v->expr);
            v->expr = (struct enode *) 0;
            v->flags &= ~is_strexpr;
        }
        if (is_date) {
            v->v = date;
            v->flags |= ( is_changed | is_valid );
        }
    } else {
        if (p) lines = count_text_lines(p);
        if (p) free(p);                     // This prevents leaks in string formulas - missing in old sc
        p = NULL;

        efree(v->expr);
        v->expr = se;

        hold_external++;                         // it was already evaluated above, and its errors were shown
        hold_errors = error_count != errors;
        has_lua = 0;
        p = seval(sh, v, se, 1);                 /* ADDED for #652 - here we store the cell dependences in a graph */
        hold_external--;
        hold_errors = 0;
        if (p) scxfree(p);                    /***/

        // shown until the formula is evaluated. not done in let(), as the text of the cell would be lost
        if (has_lua) {
            if (v->label) scxfree(v->label);
            v->label = strcpy(scxmalloc(sizeof("LUA")), "LUA");
        }

        v->flags |= (is_changed | is_strexpr);
        if (flushdir < 0) v->flags |= is_leftflush;

        if (flushdir == 0)
            v->flags |= is_label;
        else
            v->flags &= ~is_label;
    }
    // show all the lines of the text. a sheet has the height of its rows
    if (! roman->loading) grow_row(sh, v->row, lines);
    roman->modflg++;
    if (( v->trigger  ) && ((v->trigger->flag & TRG_WRITE) == TRG_WRITE)) do_trigger(v,TRG_WRITE);

#ifdef UNDO
    if (! roman->loading) {
        add_undo_row_format(v->row, 'A', sh->row_format[v->row]);
        // here we also save in undostruct, all the ents that depends on the deleted ones (after change)
        copy_to_undostruct(sh, v->row, v->col, v->row, v->col, UNDO_ADD, HANDLE_DEPS, NULL);
        if (deps != NULL) {
            free(deps);
            deps = NULL;
        }
        end_undo_action();
    }
#endif
    return;
}


/**
 * \brief format_cell()
 * \param[in] struct sheet * sh
 * \param[in] v1
 * \param[in] v2
 * \param[in] s
 * \return none
 */
void format_cell(struct sheet * sh, struct ent * v1, struct ent * v2, char *s) {
    int r, c;
    struct ent *n;
    int maxr, maxc;
    int minr, minc;

    maxr = v2->row;
    maxc = v2->col;
    minr = v1->row;
    minc = v1->col;
    if (minr>maxr) r = maxr, maxr = minr, minr = r;
    if (minc>maxc) c = maxc, maxc = minc, minc = c;
    checkbounds(sh, &maxr, &maxc);
    if (minr < 0) minr = 0;
    if (minc < 0) minc = 0;

    session->cur_doc->modflg++;

    for (r = minr; r <= maxr; r++)
        for (c = minc; c <= maxc; c++) {
            n = lookat(sh, r, c);
            if (locked_cell(sh, n->row, n->col))
                continue;
            if (n->format)
                scxfree(n->format);
            n->format = 0;
            if (s && *s != '\0')
                n->format = strcpy(scxmalloc( (unsigned) (strlen(s) + 1)), s);
            n->flags |= is_changed;
        }
    return;
}


/**
 * \brief Say if an expression is a constant or not
 * \param[in] e
 * \return 1 function is an expression
 * \return 0 function is not an expression
 */
int constant(struct enode *e) {
    return e == NULL
     || e->op == O_CONST
     || e->op == O_SCONST
     || (e->op == 'm' && constant(e->e.o.left))
     || (e->op != O_VAR
         && !(e->op & REDUCE)
         && constant(e->e.o.left)
         && constant(e->e.o.right)
         && e->op != EXT     /* functions look like constants but aren't */
#ifdef XLUA
         && e->op != LUA
#endif
         && e->op != NVAL
         && e->op != SVAL
         && e->op != NOW
         && e->op != MYROW
         && e->op != MYCOL
         && e->op != COLORIZE
         && e->op != LASTROW
         && e->op != LASTCOL
         && e->op != NUMITER
         && e->op != FILENAME
         && optimize );
}


/**
 * \brief efree()
 * \param[in] e
 * \return none
 */
void efree(struct enode * e) {
    if (e) {
        /* for get ent ---> */
        if (e->e.r.left.vp && e->e.r.left.vf & GET_ENT) {
            efree(e->e.r.left.expr);
            e->e.r.left.expr = NULL;
        }
        if (e->e.r.right.vp && e->e.r.right.vf & GET_ENT) {
            efree(e->e.r.right.expr);
            e->e.r.right.expr = NULL;
        } /* <-- for get ent */

        if (e->op != O_VAR && e->op != O_CONST && e->op != O_SCONST && !(e->op & REDUCE) && e->op != ERR_) {
            if (e->e.o.left) efree(e->e.o.left);
            e->e.o.left = NULL;
            if (e->e.o.right) efree(e->e.o.right);
            e->e.o.right = NULL;
        }
        if (e->op == O_SCONST && e->e.s) {
            scxfree(e->e.s);
            e->e.s = NULL;
        } else if ((e->op == EXT || e->op == LUA) && e->e.o.s) {
            scxfree(e->e.o.s);
            e->e.o.s = NULL;
            if (e->e.o.left) efree(e->e.o.left);
            e->e.o.left = NULL;
            if (e->e.o.right) efree(e->e.o.right);
            e->e.o.right = NULL;
        }
        scxfree((char *) e);
        e = (struct enode *) 0;
    }
}


/**
 * \brief Check if an expression has a reference to a sheet
 * \param[in] e expression
 * \param[in] sh sheet
 * \return 1 if there is any reference. 0 otherwise
 */
int refers_to_sheet(struct enode * e, struct sheet * sh) {
    if (e == NULL) return 0;

    switch (e->op) {
        case O_CONST:
        case O_SCONST:
        case ERR_:
        case REF_:
            return 0;
        case O_VAR:
            return e->e.v.sheet == sh || (e->e.v.vf & GET_ENT && refers_to_sheet(e->e.v.expr, sh));
    }

    if (e->op & REDUCE)
        return e->e.r.left.sheet == sh || e->e.r.right.sheet == sh ||
               (e->e.r.left.vf & GET_ENT && refers_to_sheet(e->e.r.left.expr, sh)) ||
               (e->e.r.right.vf & GET_ENT && refers_to_sheet(e->e.r.right.expr, sh));

    return refers_to_sheet(e->e.o.left, sh) || refers_to_sheet(e->e.o.right, sh);
}


/**
 * \brief Check if an expression refers directly to a cell of a range
 * \details For ranges, their first and last cells are checked.
 * All the expression is checked, even what was not needed to evaluate it.
 * \param[in] e expression
 * \param[in] sh sheet of the range
 * \param[in] r1
 * \param[in] c1
 * \param[in] r2
 * \param[in] c2
 * \return 1 if there is any reference. 0 otherwise
 */
int refers_to_range(struct enode * e, struct sheet * sh, int r1, int c1, int r2, int c2) {
#define ENT_IN_RANGE(x) (((x).sheet == sh && (x).vp != NULL && (x).vp->row >= r1 && (x).vp->row <= r2 && (x).vp->col >= c1 && (x).vp->col <= c2) || \
                         ((x).vf & GET_ENT && refers_to_range((x).expr, sh, r1, c1, r2, c2)))
    if (e == NULL) return 0;

    switch (e->op) {
        case O_CONST:
        case O_SCONST:
        case ERR_:
        case REF_:
            return 0;
        case O_VAR:
            return ENT_IN_RANGE(e->e.v);
    }

    if (e->op & REDUCE) return ENT_IN_RANGE(e->e.r.left) || ENT_IN_RANGE(e->e.r.right);

    return refers_to_range(e->e.o.left, sh, r1, c1, r2, c2) || refers_to_range(e->e.o.right, sh, r1, c1, r2, c2);
#undef ENT_IN_RANGE
}


/**
 * \brief Turn an expression into @ref
 * \param[in] e
 * \return none
 */
static void set_ref_error(struct enode * e) {
    // free what depends on e, but keep e: other enode may be pointing to it
    struct enode * old = (struct enode *) scxmalloc((unsigned) sizeof(struct enode));
    *old = *e;
    efree(old);
    memset(&(e->e), 0, sizeof(e->e));
    e->op = REF_;
    return;
}


/**
 * \brief Replace with @ref the references to a sheet that is about to be deleted
 * \param[in] e expression
 * \param[in] sh sheet to be deleted
 * \return none
 */
void remove_sheet_refs(struct enode * e, struct sheet * sh) {
    if (e == NULL) return;

    switch (e->op) {
        case O_CONST:
        case O_SCONST:
        case ERR_:
        case REF_:
            return;
        case O_VAR:
            if (e->e.v.sheet == sh) set_ref_error(e);
            else if (e->e.v.vf & GET_ENT) remove_sheet_refs(e->e.v.expr, sh);
            return;
    }

    // functions over a range, like @sum, have it on the left.
    // the entire function has to be replaced, since it always expects a range there
    struct enode * range = e->op & REDUCE ? e : e->e.o.left;
    if (range != NULL && range->op & REDUCE) {
        if (range->e.r.left.sheet == sh || range->e.r.right.sheet == sh) {
            set_ref_error(e);
            return;
        }
        if (range->e.r.left.vf & GET_ENT) remove_sheet_refs(range->e.r.left.expr, sh);
        if (range->e.r.right.vf & GET_ENT) remove_sheet_refs(range->e.r.right.expr, sh);
        if (range == e) return;
    } else
        remove_sheet_refs(e->e.o.left, sh);

    remove_sheet_refs(e->e.o.right, sh);
    return;
}


/**
 * \brief Fix an end of a range when cells are going to be deleted
 * \param[in] p end of the range
 * \param[in] o the other end
 * \param[in] sh sheet of the range
 * \param[in] r1 cells to delete
 * \param[in] c1
 * \param[in] r2
 * \param[in] c2
 * \param[in] up set if the cells below are moved up. If not, the ones at the right are moved to the left
 * \return ent for that end
 */
static struct ent * fix_range_end(struct ent * p, struct ent * o, struct sheet * sh, int r1, int c1, int r2, int c2, int up) {
    if (up) {
        if (p->col < c1 || p->col > c2 || p->row < r1) return p;        // this cell remains in its place
        if (o->col < c1 || o->col > c2)                                 // the range is wider than what is moved,
            return lookat(sh, p->row + r2 - r1 + 1, p->col);            // so it has to remain in its place
        if (p->row > r2) return p;                                      // it is moved
        return lookat(sh, o->row > r2 ? r2 + 1 : r1 - 1, p->col);       // it is deleted: use the closest one
    }
    if (p->row < r1 || p->row > r2 || p->col < c1) return p;
    if (o->row < r1 || o->row > r2) return lookat(sh, p->row, p->col + c2 - c1 + 1);
    if (p->col > c2) return p;
    return lookat(sh, p->row, o->col > c2 ? c2 + 1 : c1 - 1);
}


/**
 * \brief Fix the references of an expression to cells that are about to be deleted
 * \details It has to be called before the cells are deleted and the other ones are moved.
 * A reference to one of the cells, or to a range that has just those cells, is
 * replaced with @ref. A range that has others is reduced.
 * \param[in] e expression
 * \param[in] sh sheet of the cells to delete
 * \param[in] r1 cells to delete
 * \param[in] c1
 * \param[in] r2
 * \param[in] c2
 * \param[in] up set if the cells below are moved up. If not, the ones at the right are moved to the left
 * \return none
 */
void remove_range_refs(struct enode * e, struct sheet * sh, int r1, int c1, int r2, int c2, int up) {
#define DELETED(p) ((p)->row >= r1 && (p)->row <= r2 && (p)->col >= c1 && (p)->col <= c2)
    if (e == NULL) return;

    switch (e->op) {
        case O_CONST:
        case O_SCONST:
        case ERR_:
        case REF_:
            return;
        case O_VAR:
            if (e->e.v.vf & GET_ENT) remove_range_refs(e->e.v.expr, sh, r1, c1, r2, c2, up);
            else if (e->e.v.sheet == sh && e->e.v.vp != NULL && DELETED(e->e.v.vp)) set_ref_error(e);
            return;
    }

    // as in remove_sheet_refs, functions over a range have it on the left
    struct enode * range = e->op & REDUCE ? e : e->e.o.left;
    if (range != NULL && range->op & REDUCE) {
        struct ent_ptr * left = &(range->e.r.left), * right = &(range->e.r.right);
        if (left->vf & GET_ENT || right->vf & GET_ENT) {
            if (left->vf & GET_ENT) remove_range_refs(left->expr, sh, r1, c1, r2, c2, up);
            if (right->vf & GET_ENT) remove_range_refs(right->expr, sh, r1, c1, r2, c2, up);
        } else if (left->sheet == sh) {
            struct ent * l = left->vp, * r = right->vp;
            if (DELETED(l) && DELETED(r)) {
                set_ref_error(e);
                return;
            }
            left->vp = fix_range_end(l, r, sh, r1, c1, r2, c2, up);
            right->vp = fix_range_end(r, l, sh, r1, c1, r2, c2, up);
        }
        if (range == e) return;
    } else
        remove_range_refs(e->e.o.left, sh, r1, c1, r2, c2, up);

    remove_range_refs(e->e.o.right, sh, r1, c1, r2, c2, up);
    return;
#undef DELETED
}


/**
 * \brief Keep in their place the ranges that are wider than the cells that were shifted
 * \details It has to be called after the cells were shifted down or right. The ends
 * of a range follow their cells, but if just one of them was in what was
 * shifted, the range would include other cells.
 * \param[in] e expression
 * \param[in] sh sheet of the cells that were shifted
 * \param[in] r1 cells that were inserted
 * \param[in] c1
 * \param[in] r2
 * \param[in] c2
 * \param[in] down set if the cells were shifted down. If not, to the right
 * \return none
 */
void keep_wide_ranges(struct enode * e, struct sheet * sh, int r1, int c1, int r2, int c2, int down) {
    if (e == NULL) return;

    switch (e->op) {
        case O_CONST:
        case O_SCONST:
        case O_VAR:
        case ERR_:
        case REF_:
            return;
    }

    if (e->op & REDUCE) {
        struct ent_ptr * left = &(e->e.r.left), * right = &(e->e.r.right);
        if (left->sheet != sh || left->vf & GET_ENT || right->vf & GET_ENT) return;

        struct ent * l = left->vp, * r = right->vp;
        if (down) {
            int l_in = l->col >= c1 && l->col <= c2, r_in = r->col >= c1 && r->col <= c2;
            if (l_in && ! r_in && l->row > r2) left->vp = lookat(sh, l->row - (r2 - r1 + 1), l->col);
            if (r_in && ! l_in && r->row > r2) right->vp = lookat(sh, r->row - (r2 - r1 + 1), r->col);
        } else {
            int l_in = l->row >= r1 && l->row <= r2, r_in = r->row >= r1 && r->row <= r2;
            if (l_in && ! r_in && l->col > c2) left->vp = lookat(sh, l->row, l->col - (c2 - c1 + 1));
            if (r_in && ! l_in && r->col > c2) right->vp = lookat(sh, r->row, r->col - (c2 - c1 + 1));
        }
        return;
    }

    keep_wide_ranges(e->e.o.left, sh, r1, c1, r2, c2, down);
    keep_wide_ranges(e->e.o.right, sh, r1, c1, r2, c2, down);
    return;
}


/**
 * \brief Adjust the relative references of an expression whose cell is moved to other row
 * \details It is done as if the cell was copied. The rows with a $, and the references to
 * other sheets, are not modified. What would be before the first row is replaced with @ref.
 * \param[in] e expression
 * \param[in] sh sheet of the cell
 * \param[in] delta number of rows
 * \return none
 */
void adjust_row_refs(struct enode * e, struct sheet * sh, int delta) {
#define MOVED(x) ((x).sheet == sh && ! ((x).vf & (FIX_ROW | GET_ENT)))
    if (e == NULL || delta == 0) return;

    switch (e->op) {
        case O_CONST:
        case O_SCONST:
        case ERR_:
        case REF_:
            return;
        case O_VAR:
            if (e->e.v.vf & GET_ENT) adjust_row_refs(e->e.v.expr, sh, delta);
            else if (MOVED(e->e.v)) {
                if (e->e.v.vp->row + delta < 0) set_ref_error(e);
                else e->e.v.vp = lookat(sh, e->e.v.vp->row + delta, e->e.v.vp->col);
            }
            return;
    }

    // as in remove_sheet_refs, functions over a range have it on the left
    struct enode * range = e->op & REDUCE ? e : e->e.o.left;
    if (range != NULL && range->op & REDUCE) {
        struct ent_ptr * left = &(range->e.r.left), * right = &(range->e.r.right);
        if ((MOVED(*left) && left->vp->row + delta < 0) || (MOVED(*right) && right->vp->row + delta < 0)) {
            set_ref_error(e);
            return;
        }
        if (left->vf & GET_ENT) adjust_row_refs(left->expr, sh, delta);
        else if (MOVED(*left)) left->vp = lookat(sh, left->vp->row + delta, left->vp->col);
        if (right->vf & GET_ENT) adjust_row_refs(right->expr, sh, delta);
        else if (MOVED(*right)) right->vp = lookat(sh, right->vp->row + delta, right->vp->col);
        if (range == e) return;
    } else
        adjust_row_refs(e->e.o.left, sh, delta);

    adjust_row_refs(e->e.o.right, sh, delta);
    return;
#undef MOVED
}


/**
 * \brief Forget the sheet of the last search if it is about to be deleted
 * \details What was searched is kept, so n and N can repeat it in other sheet
 * \param[in] sh sheet to be deleted
 * \return none
 */
void clean_search_by_sheet(struct sheet * sh) {
    if (gs.g_sheet == sh) gs.g_sheet = NULL;
    return;
}


/**
 * \brief label()
 * \param[in] v
 * \param[in] s
 * \param[in] flushdir
 * \return none
 */
void label(struct ent * v, char * s, int flushdir) {
    struct roman * roman = session->cur_doc;
    if (v) {
        /*if (flushdir == 0 && v->flags & is_valid) {
            struct ent * tv;
            if (v->col > 0 && ((tv=lookat(v->row, v->col-1))->flags & is_valid) == 0)
            v = tv, flushdir = 1;
            else if (((tv=lookat(v->row, v->col+1))->flags & is_valid) == 0)
            v = tv, flushdir = -1;
            else flushdir = -1;
        }*/
        if (v->label) {
            scxfree((char *)(v->label));
        }
        if (s && s[0]) {
            v->label = scxmalloc((unsigned)(strlen(s)+1));
            (void) strcpy (v->label, s);
        } else
            v->label = (char *) 0;
        if (flushdir<0) v->flags |= is_leftflush;
        else v->flags &= ~is_leftflush;
        if (flushdir==0) v->flags |= is_label;
        else v->flags &= ~is_label;
        roman->modflg++;
    }
}


/**
 * \brief Make sure that there is space in line for a number of bytes
 * \details The content is kept, but line can change its address.
 * \param[in] size it includes the final \0
 * \return none
 */
void line_reserve(size_t size) {
    static size_t line_size = 0;
    if (size <= line_size) return;

    size_t new_size = line_size ? line_size : FBUFLEN;
    while (new_size < size) new_size *= 2;

    char * p = realloc(line, new_size);
    if (p == NULL) {
        fprintf(stderr, "Not enough memory\n");
        exit(1);
    }
    if (line == NULL) p[0] = '\0';
    line = p;
    line_size = new_size;
    return;
}


/**
 * \brief Add a string to line, at linelim
 * \param[in] s
 * \return none
 */
void line_add_str(const char * s) {
    size_t len = strlen(s);
    line_reserve(linelim + len + 1);
    memcpy(line + linelim, s, len + 1);
    linelim += len;
    return;
}


/**
 * \brief Add a character to line, at linelim
 * \param[in] c
 * \return none
 */
void line_add_char(char c) {
    line_reserve(linelim + 2);
    line[linelim++] = c;
    line[linelim] = '\0';
    return;
}


/**
 * \brief Add a text to line, with a backslash before each double quote
 * \details That is how quotes are written in formulas and commands. It is removed by unescape_quotes()
 * \param[in] s
 * \return none
 */
void line_add_escaped(const char * s) {
    for (; *s != '\0'; s++) {
        if (*s == '"') line_add_char('\\');
        line_add_char(*s);
    }
}


/**
 * \brief Add a text to line, between double quotes
 * \param[in] s
 * \return none
 */
void line_add_quoted(const char * s) {
    line_add_char('"');
    line_add_escaped(s);
    line_add_char('"');
}


/* if it is not NULL, references are written as in Excel, for a cell of this sheet. See decodev() */
static struct sheet * excel_refs = NULL;


/**
 * \brief Get the formula of a cell in line, with its references as in Excel
 * \details The first row is 1, and the names of other sheets are written as 'My sheet'!A1
 * \param[in] sh
 * \param[in] row
 * \param[in] col
 * \return none
 */
void editexp_excel(struct sheet * sh, int row, int col) {
    excel_refs = sh;
    linelim = 0;
    editexp(sh, row, col);
    linelim = -1;
    excel_refs = NULL;
}


/**
 * \brief Add the name of a sheet to line, as in the formulas of Excel
 * \details It goes between single quotes if it has something that is not a letter,
 * or if it could be other thing: R and C are rows and columns, and TRUE and FALSE values.
 * \param[in] name
 * \return none
 */
static void line_add_excel_sheet(const char * name) {
    static const char * reserved[] = { "R", "C", "RC", "TRUE", "FALSE" };
    const char * s;
    int quotes = name[0] == '\0';
    size_t i;
    for (s = name; *s != '\0'; s++)
        if (! ((*s >= 'a' && *s <= 'z') || (*s >= 'A' && *s <= 'Z'))) quotes = 1;
    for (i = 0; i < sizeof(reserved) / sizeof(reserved[0]); i++)
        if (! strcasecmp(name, reserved[i])) quotes = 1;

    if (quotes) line_add_char('\'');
    for (s = name; *s != '\0'; s++) {
        if (*s == '\'') line_add_char('\'');
        line_add_char(*s);
    }
    if (quotes) line_add_char('\'');
    line_add_char('!');
}


/**
 * \brief decodev()
 * \param[in] v
 * \return none
 */
void decodev(struct ent_ptr v) {
    struct range * r;
    if (excel_refs != NULL) {
        if (v.sheet != NULL && v.sheet != excel_refs) line_add_excel_sheet(v.sheet->name);
    } else if (v.sheet != NULL) {
        line_add_str("{\"");
        line_add_str(v.sheet->name);
        line_add_str("\"}!");
    }
    //if ( ! v.vp || v.vp->flags & is_deleted)
    //    (void) sprintf(line + linelim, "@ERR");
    //else
    // the names of cells and ranges are not known by Excel
    if ( excel_refs == NULL && !find_range( (char *) 0, 0, v.vp, v.vp, &r) && !r->r_is_range) {
        line_add_str(r->r_name);
    } else if (v.vf == GET_ENT) {
        line_add_str("@getent(");
        if (v.expr && v.expr->e.o.left) decompile(v.expr->e.o.left, 0);
        line_add_char(',');
        if (v.expr && v.expr->e.o.right) decompile(v.expr->e.o.right, 0);
        line_add_char(')');
    } else {
        char ref[32];
        (void) snprintf(ref, sizeof(ref), "%s%s%s%d", v.vf & FIX_COL ? "$" : "", coltoa(v.vp->col), v.vf & FIX_ROW ? "$" : "", v.vp->row + (excel_refs != NULL));
        line_add_str(ref);
    }
    return;
}


/**
 * \brief coltoa()
 * \details converts a number representing a column to its name.
 * Example 3 to "D"
 * \param[in] col
 * \return none
 */
char * coltoa(int col) {
    static char rname[3];
    char *p = rname;

    if (col > 25) {
        *p++ = col/26 + 'A' - 1;
        col %= 26;
    }
    *p++ = col+'A';
    *p = '\0';
    return (rname);
}


/**
 * \brief decompile_list()
 * \details To make list elements come out in the same order
 * they were entered, we must do a depth-first eval of the
 * ELIST tree.
 * \param[in] p
 * \return none
 */
void decompile_list(struct enode *p) {
    if (!p) return;
    decompile_list(p->e.o.left);    /* depth first */
    decompile(p->e.o.right, 0);
    line_add_char(',');
}


/**
 * \brief decompile()
 * \param[in] e
 * \param[in] priority
 * \return none
 */
void decompile(struct enode *e, int priority) {
    char num[32];
    if (e) {
    int mypriority;
    switch (e->op) {
    default: mypriority = 99; break;
    case ';': mypriority = 1; break;
    case '?': mypriority = 2; break;
    case ':': mypriority = 3; break;
    case '|': mypriority = 4; break;
    case '&': mypriority = 5; break;
    case '<': case '=': case '>': mypriority = 6; break;
    case '+': case '-': case '#': mypriority = 8; break;
    case '*': case '/': case '%': mypriority = 10; break;
    case '^': mypriority = 12; break;
    }
    if (mypriority<priority) line_add_char('(');
    switch (e->op) {
    case 'f':
            line_add_str("@fixed ");
            decompile(e->e.o.left, 30);
            break;
    case 'F':
            line_add_str("(@fixed)");
            decompile(e->e.o.left, 30);
            break;
    case 'm':
            if (priority != 0) line_add_char('(');
            line_add_char('-');
            decompile(e->e.o.left, 30);
            if (priority != 0) line_add_char(')');
            break;
    case '!':
            line_add_char('!');
            decompile(e->e.o.left, 30);
            break;
    case O_VAR:
            decodev(e->e.v);
            break;

    case O_CONST:
            (void) snprintf(num, sizeof(num), "%.15g", e->e.k);
            line_add_str(num);
            break;

    case O_SCONST:
            line_add_quoted(e->e.s);
            break;

    case SUM    : index_arg("@sum", e); break;
    case PROD   : index_arg("@prod", e); break;
    case AVG    : index_arg("@avg", e); break;
    case COUNT  : index_arg("@count", e); break;
    case STDDEV : index_arg("@stddev", e); break;
    case MAX    : index_arg("@max", e); break;
    case MIN    : index_arg("@min", e); break;
    case REDUCE | 'R': range_arg("@rows(", e); break;
    case REDUCE | 'C': range_arg("@cols(", e); break;
    case GETENT: two_arg("@getent(", e); break;
    case FROW:   one_arg("@frow(", e); break;
    case FCOL:   one_arg("@fcol(", e); break;
    case ABS:    one_arg("@abs(", e); break;
    case ACOS:   one_arg("@acos(", e); break;
    case ASIN:   one_arg("@asin(", e); break;
    case ATAN:   one_arg("@atan(", e); break;
    case ATAN2:  two_arg("@atan2(", e); break;
    case CEIL:   one_arg("@ceil(", e); break;
    case COS:    one_arg("@cos(", e); break;
    case EXP:    one_arg("@exp(", e); break;
    case FABS:   one_arg("@fabs(", e); break;
    case FLOOR:  one_arg("@floor(", e); break;
    case HYPOT:  two_arg("@hypot(", e); break;
    case LOG:    one_arg("@ln(", e); break;
    case LOG10:  one_arg("@log(", e); break;
    case POW:    two_arg("@pow(", e); break;
    case SIN:    one_arg("@sin(", e); break;
    case SQRT:   one_arg("@sqrt(", e); break;
    case TAN:    one_arg("@tan(", e); break;
    case DTR:    one_arg("@dtr(", e); break;
    case RTD:    one_arg("@rtd(", e); break;
    case RND:    one_arg("@rnd(", e); break;
    case ROUND:  two_arg("@round(", e); break;
    case HOUR:   one_arg("@hour(", e); break;
    case MINUTE: one_arg("@minute(", e); break;
    case SECOND: one_arg("@second(", e); break;
    case MONTH:  one_arg("@month(", e); break;
    case DAY:    one_arg("@day(", e); break;
    case YEAR:   one_arg("@year(", e); break;
    case NOW:
            line_add_str("@now");
            break;
    case DATE:
            if (e->e.o.right)
                two_arg("@date(", e);
            else
                one_arg("@date(", e);
            break;
    case FMT:   two_arg("@fmt(", e); break;
    case UPPER: one_arg("@upper(", e); break;
    case LOWER: one_arg("@lower(", e); break;
    case CAPITAL: one_arg("@capital(", e); break;
    case DTS:   three_arg("@dts(", e); break;
    case TTS:   three_arg("@tts(", e); break;
    case STON:  one_arg("@ston(", e); break;
    case ASCII: one_arg("@ascii(", e); break;
    case SLEN:  one_arg("@slen(", e); break;
    case EQS:   two_arg("@eqs(", e); break;
    case LMAX:  list_arg("@max(", e); break;
    case LMIN:  list_arg("@min(", e); break;
    case FV:    three_arg("@fv(", e); break;
    case PV:    three_arg("@pv(", e); break;
    case PMT:   three_arg("@pmt(", e); break;
    case NVAL:  e->e.o.right->op == ',' ? three_arg("@nval(", e) : two_arg("@nval(", e); break;
    case SVAL:  e->e.o.right->op == ',' ? three_arg("@sval(", e) : two_arg("@sval(", e); break;
    case EXT:   two_arg("@ext(", e); break;
    case EVALUATE: one_arg("@evaluate(", e); break;
    case SEVALUATE: one_arg("@sevaluate(", e); break;
    case COLORIZE: index_arg("@colorize", e); break;
#ifdef XLUA
    case LUA:   two_arg("@lua(", e); break;
#endif
    case SUBSTR:  three_arg("@substr(", e); break;
    case REPLACE: three_arg("@replace(", e); break;
    case STINDEX: index_arg("@stindex", e); break;
    case INDEX: index_arg("@index", e); break;
    case LOOKUP:  index_arg("@lookup", e); break;
    case HLOOKUP: two_arg_index("@hlookup", e); break;
    case VLOOKUP: two_arg_index("@vlookup", e); break;
    case IF:    three_arg("@if(", e); break;
    case MYROW:
            line_add_str("@myrow");
            break;
    case MYCOL:
            line_add_str("@mycol");
            break;
    case LASTROW:
            line_add_str("@lastrow");
            break;
    case LASTCOL:
            line_add_str("@lastcol");
            break;
    case COLTOA:   one_arg( "@coltoa(", e); break;
    case CHR:      one_arg( "@chr(", e); break;
    case FILENAME: one_arg( "@filename(", e); break;
    case NUMITER:
            line_add_str("@numiter");
            break;
    case ERR_:
            line_add_str("@err");
            break;
    case REF_:
            line_add_str("@ref");
            break;
    case PI_:
            line_add_str("@pi");
            break;
    case BLACK:
            line_add_str("@black");
            break;
    case RED:
            line_add_str("@red");
            break;
    case GREEN:
            line_add_str("@green");
            break;
    case YELLOW:
            line_add_str("@yellow");
            break;
    case BLUE:
            line_add_str("@blue");
            break;
    case MAGENTA:
            line_add_str("@magenta");
            break;
    case CYAN:
            line_add_str("@cyan");
            break;
    case WHITE:
            line_add_str("@white");
            break;
    case DEFAULT_COLOR:
            line_add_str("@default_color");
            break;
    case FACT:    one_arg("@fact(", e); break;
    default:
            decompile(e->e.o.left, mypriority);
            line_add_char(e->op);
            decompile(e->e.o.right, mypriority+1);
            break;
    }
    if (mypriority<priority) line_add_char(')');
    } else line_add_char('?');
}


/**
 * \brief index_arg()
 * \param[in] s
 * \param[in] e
 * \return none
 */
void index_arg(char *s, struct enode *e) {
    if (e->e.o.right && e->e.o.right->op == ',') {
        two_arg_index(s, e);
        return;
    }
    line_add_str(s);
    range_arg("(", e->e.o.left);
    linelim--;
    if (e->e.o.right) {
        line_add_char(',');
        decompile(e->e.o.right, 0);
    }
    line_add_char(')');
}


/**
 * \brief two_arg_index()
 * \param[in] s
 * \param[in] e
 * \return none
 */
void two_arg_index(char *s, struct enode *e) {
    line_add_str(s);
    range_arg("(", e->e.o.left);
    linelim--;
    line_add_char(',');
    decompile(e->e.o.right->e.o.left, 0);
    line_add_char(',');
    decompile(e->e.o.right->e.o.right, 0);
    line_add_char(')');
}


/**
 * \brief list_arg()
 * \param[in] s
 * \param[in] e
 * \return none
 */
void list_arg(char *s, struct enode *e) {
    line_add_str(s);

    decompile(e->e.o.right, 0);
    line_add_char(',');
    decompile_list(e->e.o.left);
    line[linelim - 1] = ')';
}


/**
 * \brief one_arg()
 * \param[in] s
 * \param[in] e
 * \return none
 */
void one_arg(char *s, struct enode *e) {
    line_add_str(s);
    decompile(e->e.o.left, 0);
    line_add_char(')');
}


/**
 * \brief two_arg()
 * \param[in] s
 * \param[in] e
 * \return none
 */
void two_arg(char *s, struct enode *e) {
    line_add_str(s);
    decompile(e->e.o.left, 0);
    line_add_char(',');
    decompile (e->e.o.right, 0);
    line_add_char(')');
}


/**
 * \brief three_arg()
 * \param[in] s
 * \param[in] e
 * \return none
 */
void three_arg(char *s, struct enode *e) {
    line_add_str(s);
    decompile(e->e.o.left, 0);
    line_add_char(',');
    decompile(e->e.o.right->e.o.left, 0);
    line_add_char(',');
    decompile (e->e.o.right->e.o.right, 0);
    line_add_char(')');
}


/**
 * \brief range_arg()
 * \param[in] s
 * \param[in] e
 * \return none
 */
void range_arg(char *s, struct enode *e) {
    struct range *r;

    line_add_str(s);
    if (excel_refs == NULL && ! find_range((char *)0, 0, e->e.r.left.vp, e->e.r.right.vp, &r) && r->r_is_range) {
        line_add_str(r->r_name);
    } else {
        struct ent_ptr right = e->e.r.right;
        if (excel_refs != NULL) right.sheet = NULL; // it is just in the first one: ONE!A1:A3
        decodev(e->e.r.left);
        line_add_char(':');
        decodev(right);
    }
    line_add_char(')');
}


/**
 * \brief editfmt()
 * \param[in] struct sheet * sh
 * \param[in] row
 * \param[in] col
 * \return none
 */
void editfmt(struct sheet * sh, int row, int col) {
    struct ent * p = lookat(sh, row, col);
    if (p->format) {
        (void) sprintf(line, "fmt %s \"", v_name(row, col));
        linelim = strlen(line);
        line_add_str(p->format);
        line_add_char('"');
    }
}


/**
 * \brief editv()
 * \param[in] struct sheet * sh
 * \param[in] row
 * \param[in] col
 * \return none
 */
void editv(struct sheet * sh, int row, int col) {
    struct ent *p;

    p = lookat(sh, row, col);
    (void) sprintf(line, "let %s = ", v_name(row, col));
    linelim = strlen(line);
    if (p->flags & is_valid || p->expr) {
        if (p->flags & is_strexpr || p->expr == NULL) {
            (void) sprintf(line+linelim, "%.15g", p->v);
            linelim = strlen(line);
        } else
            editexp(sh, row, col);
    }
}


/**
 * \brief editexp()
 * \param[in] struct sheet * sh
 * \param[in] row
 * \param[in] col
 * \return none
 */
void editexp(struct sheet * sh, int row, int col) {
    struct ent * p;
    p = lookat(sh, row, col);
    //if ( !p || !p->expr ) return; 21/06/2014
    decompile(p->expr, 0);
    line[linelim] = '\0';
}


/**
 * \brief edits()
 * \param[in] struct sheet * sh
 * \param[in] row
 * \param[in] col
 * \param[in] saveinfile
 * \return none
 */
void edits(struct sheet * sh, int row, int col, int saveinfile) {
    struct ent *p;
    p = lookat(sh, row, col);

    if (saveinfile) {
        if (p->flags & is_label)
               (void) sprintf(line, "label %s = ", v_name(row, col));
        else
            (void) sprintf(line, "%sstring %s = ", ((p->flags & is_leftflush) ? "left" : "right"), v_name(row, col));
    }

    linelim = strlen(line);
    if (p->flags & is_strexpr && p->expr) {
    editexp(sh, row, col);
    } else if (p->label) {
        if (saveinfile) line_add_quoted(p->label);
        else line_add_escaped(p->label);
    } else {
        line_add_char('"');
    }
 }


/**
 * \brief dateformat()
 * \param[in] struct sheet * sh
 * \param[in] v1
 * \param[in] v2
 * \param[in] fmt
 * \param[in] others 1 to read also other dates that cannot be confused, as 01 Mar 2020 or 2020-03-01
 * \return none
 */
int dateformat(struct sheet * sh, struct ent *v1, struct ent *v2, char * fmt, int others) {
    if ( ! fmt || *fmt == '\0') return -1;

    int r, c;
    struct ent * n;
    int maxr, maxc;
    int minr, minc;

    maxr = v2->row;
    maxc = v2->col;
    minr = v1->row;
    minc = v1->col;
    if (minr>maxr) r = maxr, maxr = minr, minr = r;
    if (minc>maxc) c = maxc, maxc = minc, minc = c;
    checkbounds(sh, &maxr, &maxc);
    if (minr < 0) minr = 0;
    if (minc < 0) minc = 0;

    #ifdef UNDO
    create_undo_action();
    copy_to_undostruct(sh, minr, minc, maxr, maxc, UNDO_DEL, IGNORE_DEPS, NULL);
    #endif
    for (r = minr; r <= maxr; r++) {
        for (c = minc; c <= maxc; c++) {
            n = lookat(sh, r, c);
            if (locked_cell(sh, n->row, n->col) || ! (n)->label || n->label[0] == '\0') continue;

            double date;
            const char * shown = fmt;
            if (! text_to_date(n->label, fmt, &date) && ! (others && clear_text_to_date(n->label, &date, &shown))) {
                sc_error("%s: %.40s is not a date (%s). Nothing changed", v_name(r, c), n->label, fmt);
                continue;
            }

            // free all ent content but its label
            if (n->format) scxfree(n->format);
            if (n->expr) {
                GraphRemoveEdges(sh, n);
                efree(n->expr);
            }
            n->expr = NULL;

            n->v = date;
            n->flags |= ( is_changed | is_valid );
            //commented for number 3 of issue 769
            //label(n, "", -1); // free label

            // agrego formato de fecha
            n->format = 0;
            char * s = scxmalloc((unsigned)(strlen(shown)+2));
            sprintf(s, "%c", 'd');
            strcat(s, shown);
            n->format = s;
        }
    }
    #ifdef UNDO
        copy_to_undostruct(sh, minr, minc, maxr, maxc, UNDO_ADD, IGNORE_DEPS, NULL);
        end_undo_action();
    #endif
    session->cur_doc->modflg++; // increase just one time
    return 0;
}
