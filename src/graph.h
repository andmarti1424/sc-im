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
 * \file dep_graph.h
 * \author Andrés G. Martinelli <andmarti@gmail.com>
 * \date 2017-07-18
 * \brief Header file for dep_graph.c
 */

#include "sc.h"

/* The vertices are kept in a list ordered by sheet, row and column. To not go through all of it when looking for one,
 * there are also shortcuts (a skip list): one of each 4 vertices is in the list of the first level, one of each 16 in
 * the second one, and so on. */
#define GRAPH_LEVELS 8

typedef struct vertexTag {
    struct ent * ent;
    struct sheet * sheet;
    unsigned int visited; // number of the last walk that went through it. see markAllVerticesNotVisited
    int eval_visited; // just to not to collide with previous. its used in EvalBottomUp.
    int pending;      // number of edges that were not evaluated yet. its used in EvalBottomUp.
    int waiting;      // set if it is going to be evaluated. its used in eval_collected.
    unsigned int edges_id; // changes each time that the edges are removed. see range_in_graph()
    struct edgeTag * edges;
    struct edgeTag * back_edges;
    struct vertexTag * next;
    struct vertexTag * skip[GRAPH_LEVELS]; // next vertex of each level of shortcuts
    int levels;                            // number of levels this vertex is in
} vertexT;

/* For each edge, we need a link to the vertex it connects to and a link to the next edge w.r.t source vertex */
typedef struct edgeTag {
   vertexT * connectsTo;
   struct edgeTag * next;
} edgeT;

typedef struct graphCDT {
  vertexT * vertices;
  vertexT * skip[GRAPH_LEVELS];            // first vertex of each level of shortcuts
  int unordered;                           // set if cells were moved: the shortcuts can not be used until it is rebuilt
} graphCDT;

typedef struct graphCDT * graphADT;


graphADT GraphCreate();
vertexT * GraphAddVertex(graphADT graph , struct sheet * sh, struct ent * ent);
vertexT * getVertex(graphADT graph, struct sheet * sh, struct ent * ent, int create);
void GraphAddEdge(vertexT * from, vertexT * to);
int range_in_graph(struct sheet * sh, struct ent * ent, struct enode * e, int rebuild_graph);
int GraphEdgeExists(vertexT * from, vertexT * to);
void GraphRemoveEdges(struct sheet * sh, struct ent * ent);
void GraphSetUnordered();
void print_vertexs();

void destroy_list_edges(edgeT * e);
void destroy_graph (graphADT graph);
void destroy_vertex(struct sheet * sh, struct ent * ent);
void delete_reference(vertexT * v_cur, vertexT * vc, int back_reference);

void markAllVerticesNotVisited(int eval_visited);
void ents_that_depends_on(struct sheet * sh, struct ent * ent);
void ents_that_depends_on_range(struct sheet * sh, int r1, int c1, int r2, int c2);
void ents_that_refer_to_range(struct sheet * sh, int r1, int c1, int r2, int c2);
void EvalEnts(struct ent_ptr * added, struct ent_ptr * removed);
void EvalList(struct sheet * sh, struct ent_ptr * e_ori, int deltar, int deltac, int transpose);
void ents_that_depends_on_list(struct sheet * sh, struct ent_ptr * e_ori, int deltar,  int deltac, int transpose);
int GraphIsReachable(vertexT * src, vertexT * dest, int back_dep);
void rebuild_graph();
void rebuild_graph_and_eval();

void EvalAll();
void EvalBottomUp();
void EvalRange(struct sheet * sh, int tlrow, int tlcol, int brrow, int brcol);
void EvalJustOneVertex(struct sheet * sh, struct ent * p, int rebuild_graph);
