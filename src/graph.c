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
 * \file graph.c
 * \author Andrés G. Martinelli <andmarti@gmail.com>
 * \date 2021-04-29
 * \brief All the functions used to track cell dependencies
 *
 * \details This file contains all functions used for maintaining a
 * dependence graph that keeps track of all the cells that depends on
 * each other. This is done in a two way relationship.
 *
 * \details A vertex represents an ent and has in "edges", links to
 * other vertex's(ents) which the first vertex depends on.
 *
 * \details The other relationship is "back_edges". This is a pointer
 * to other vertex's and there you will keep linked all the vertex's that
 * use the first vertex in their formulas. In other words, you will keep
 * track of all the vertex's that depends on the first vertex.
 *
 * \details NOTE: an orphan vertex represents an ent that has an enode
 * that's need to be evaluated, but do not depend in another cell.
 *
 * \details EXAMPLE: with B0 = A0*2, there are two vertices, and:
 *   - B0->edges has A0:      what B0 needs
 *   - A0->back_edges has B0: who uses A0
 *
 * \details SEARCH OF A VERTEX: the vertices are in a list ordered by sheet, row and
 * column. There are also some levels of shortcuts (a skip list), and each level has
 * about one of each 4 vertices of the previous one:
 *
 *     level 2:  A0 ----------------------> A16
 *     level 1:  A0 -----> A5 ----> A9 ---> A16
 *     list:     A0 A1 ... A5 A6 A7 A8 A9 ... A16
 *
 * To find A7: in level 2, A16 is after it, so we go down. In level 1 we move to A5,
 * and A9 is after it, so we go down. In the list we go through A6, and get to A7.
 * See last_vertex_before().
 * The levels of each vertex are random, so there is nothing to rebalance. When some
 * cells are moved and others are not, the list might not be ordered for a while, and
 * the shortcuts are not used until the graph is rebuilt. See GraphSetUnordered().
 *
 * \details EVALUATION: a cell has to be evaluated after the ones it needs.
 *   - EvalJustOneVertex: just a cell. All the others use it.
 *       with rebuild_graph set, the edges of the cell are removed, and added again
 *       while its formula is evaluated by eval() and seval(). That is how the graph is
 *       built, so it must be set whenever the formula of a cell changes.
 *       if it is not set, just the value is calculated.
 *   - EvalAll: the entire graph. Used when a file is loaded, with RECALC, etc.
 *       each cell is evaluated once, when all it needs is ready. See EvalBottomUp().
 *   - EvalRange: a range, and everything that depends on it.
 *   - EvalList: the cells that were pasted, and everything that depends on them.
 *   - EvalEnts: the cells changed by undo or redo, and everything that depends on them.
 *
 * The last three follow the back_edges, and suppose that what those cells need is
 * already evaluated. That is not the case when a file is loaded, so EvalAll is used.
 * They work in two steps, so each cell is evaluated just once:
 *   1. collect_dependents() adds to deps the cells to eval, dependents first.
 *   2. eval_collected() evaluates them from the last one to the first one.
 *
 * \details Circular references: EvalAll never evaluates those cells, as what they need
 * is never ready. In the others, "visited" avoids going through a cell twice.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <setjmp.h>
#include <math.h>

#include "graph.h"
#include "interp.h"
#include "tui.h"       // for show_text
#include "sc.h"
#include "xmalloc.h"   // for scxfree
#include "macros.h"
#include "trigger.h"
#include "function.h"
#include "conf.h"

extern jmp_buf fpe_save;
extern int cellerror;    /* is there an error in this cell - TODO get rid of this */

#define CREATE_NEW(type) (type *) malloc(sizeof(type))

#define APPEND_TO_LINKLIST(firstNode, newNode, tempNode) \
   if( firstNode == NULL ) { \
      firstNode = newNode ; \
   } \
   else {      \
      tempNode = firstNode; \
      while (tempNode->next != NULL) { \
         tempNode = tempNode->next; \
      } \
      tempNode->next = newNode; \
   }

graphADT graph; /* Creates an empty graph, with no vertices. Allocate memory from the heap */

// used for saving dependencies of cells:
struct ent_ptr * deps = NULL;
int dep_size = 0;

extern struct session * session;

// incremented each time a vertex is destroyed, the graph is created, or it is evaluated: see EvalBottomUp
static unsigned int graph_changes = 0;

// incremented each time an edge is added: a formula could use other cells when it is evaluated again
static unsigned int edges_added = 0;

// number of the current walk, never 0. see markAllVerticesNotVisited
static unsigned int current_walk = 1;

// last value given to edges_id. see range_in_graph
static unsigned int last_edges_id = 0;

/************************************************************
 * These are the functions used for creating the depgraph
 * **********************************************************/

/**
 * \brief GraphCreate()
 * \return An empty graph
 */
graphADT GraphCreate() {
   graph_changes++;
   graphADT emptyGraph = (graphCDT *) calloc(1, sizeof(graphCDT));
   return emptyGraph;
}


/**
 * \brief Check if a vertex is before the position of a cell
 * \return 1 if so
 */
static int vertex_is_before(vertexT * v, struct sheet * sh, struct ent * ent) {
    if (v->sheet->id != sh->id) return v->sheet->id < sh->id;
    if (v->ent->row != ent->row) return v->ent->row < ent->row;
    return v->ent->col < ent->col;
}


/**
 * \brief Look for the last vertex that is before the position of a cell
 * \param[in] graph
 * \param[in] sh
 * \param[in] ent
 * \param[out] prev if not NULL, the last one of each level of shortcuts. NULL in the levels where there is none
 * \return the vertex. NULL if there is none
 */
static vertexT * last_vertex_before(graphADT graph, struct sheet * sh, struct ent * ent, vertexT ** prev) {
    vertexT * v = NULL, * next;
    int i;
    for (i = GRAPH_LEVELS - 1; i >= 0 && ! graph->unordered; i--) {
        while ((next = v ? v->skip[i] : graph->skip[i]) != NULL && vertex_is_before(next, sh, ent)) v = next;
        if (prev != NULL) prev[i] = v;
    }
    while ((next = v ? v->next : graph->vertices) != NULL && vertex_is_before(next, sh, ent)) v = next;
    return v;
}


/**
 * \brief Set that some cells are being moved, and others are not
 * \details The vertices might not be ordered until the graph is rebuilt, and a shortcut could skip the one that is needed
 * \return none
 */
void GraphSetUnordered() {
    if (graph != NULL) graph->unordered = 1;
}


/**
 * \brief Number of levels of shortcuts for a new vertex
 * \return 0 for three of each four vertices, 1 for three of each four of the others, and so on
 */
static int new_vertex_levels() {
    static unsigned int seed = 2463534242u; // rand() is not used, to not change what others get from it
    seed ^= seed << 13;
    seed ^= seed >> 17;
    seed ^= seed << 5;
    unsigned int bits = seed;
    int levels = 0;
    while (levels < GRAPH_LEVELS && (bits & 3) == 0) {
        levels++;
        bits >>= 2;
    }
    return levels;
}


/**
 * \brief Remove a vertex from the shortcuts
 * \details The vertex is looked for by its address, as the cells might be being moved
 * \return none
 */
static void remove_vertex_shortcuts(graphADT graph, vertexT * v) {
    int i;
    for (i = 0; i < v->levels; i++) {
        vertexT ** link = &graph->skip[i];
        while (*link != NULL && *link != v) link = &(*link)->skip[i];
        if (*link != NULL) *link = v->skip[i];
    }
    v->levels = 0;
}


/**
 * \brief GraphAddVertex
 * \details This adds the vertex sorted in the list and not at the end. Given a row and
 * column to insert as a new vertex, this function will create a new vertex
 * with those values and add it in order to the list.
 * \param[in] graph
 * \param[in] struct sheet *
 * \param[in] ent
 * \return a pointer to the new vertex
 */
vertexT * GraphAddVertex(graphADT graph, struct sheet * sh, struct ent * ent) {
    //if (ent == NULL) {
    //    sc_debug("add vertex-  null ent");
    //    return NULL;
    //}
    //sc_debug("will add vertex %d %d ", ent->row, ent->col);
    vertexT * newVertex = (vertexT *) calloc(1, sizeof(vertexT));
    newVertex->ent = ent;
    newVertex->sheet = sh;
    newVertex->levels = graph->unordered ? 0 : new_vertex_levels();

    // add it after the last one that is before it, both in the list and in the shortcuts
    vertexT * prev[GRAPH_LEVELS];
    vertexT * last = last_vertex_before(graph, sh, ent, prev);
    vertexT ** link = last ? &last->next : &graph->vertices;
    newVertex->next = *link;
    *link = newVertex;
    int i;
    for (i = 0; i < newVertex->levels; i++) {
        link = prev[i] ? &prev[i]->skip[i] : &graph->skip[i];
        newVertex->skip[i] = *link;
        *link = newVertex;
    }
    //sc_debug("Added vertex %d %d in the graph", ent->row, ent->col) ;
    return newVertex;
}


/**
 * \brief getVertex()
 *
 * \details This looks for a vertex representing a specific ent in
 * a sorted list. We search for a vertex in graph and return it if
 * found. If not found and create flag, we add add the vertex
 * (malloc it) and return it. If not found, it returns NULL.
 *
 * \param[in] graph
 * \param[in] ent
 * \param[in] create
 *
 * \return vertex if found; NULL if not found
 */
vertexT * getVertex(graphADT graph, struct sheet * sh, struct ent * ent, int create) {
   if (graph == NULL || ent == NULL || sh == NULL || (graph->vertices == NULL && !create)) return NULL;
   vertexT * last = last_vertex_before(graph, sh, ent, NULL);
   vertexT * v = last ? last->next : graph->vertices;
   if (v != NULL && v->sheet == sh && v->ent->row == ent->row && v->ent->col == ent->col) return v;
   //sc_debug("not found vertex: %d %d", ent->row, ent->col);


   /*
    * if we get to here, there is not vertex representing ent
    * we add it if 'create' flag is set to true!
    */
   return create ? GraphAddVertex(graph, sh, ent) : NULL;
}


/**
 * \brief Check if a vertex depends directly on other
 * \return 1 if there is an edge between them. 0 otherwise
 */
int GraphEdgeExists(vertexT * from, vertexT * to) {
   if (from == NULL || to == NULL) return 0;
   edgeT * e;
   for (e = from->edges; e != NULL; e = e->next)
       if (e->connectsTo == to) return 1;
   return 0;
}


/**
 * \brief Remove from the graph what a cell depends on
 * \details This has to be done when the formula of a cell is removed or
 * replaced. The cells that depend on this one are kept.
 * \param[in] sh
 * \param[in] ent
 * \return none
 */
void GraphRemoveEdges(struct sheet * sh, struct ent * ent) {
   vertexT * v = getVertex(graph, sh, ent, 0);
   if (v == NULL) return;
   edgeT * e;
   for (e = v->edges; e != NULL; e = e->next)
       delete_reference(v, e->connectsTo, 1);
   destroy_list_edges(v->edges);
   v->edges = NULL;
   v->edges_id = 0;
   return;
}


/**
 * \brief Check if the cells of the range that a function uses were added to the graph
 * \details That is done when the graph is built. But if the function is part of a condition, as in
 * \@if(A0>5,1,\@sum(B0:B9)), it is not evaluated until the condition changes, and it has to be done then.
 * If they were not, they are supposed to be added by the caller.
 * \param[in] sh
 * \param[in] ent cell of the formula
 * \param[in] e function that has the range
 * \param[in] rebuild_graph set if the graph is being built
 * \return 1 if there is no need to add them. 0 otherwise
 */
int range_in_graph(struct sheet * sh, struct ent * ent, struct enode * e, int rebuild_graph) {
    if (ent == NULL) return 1;
    vertexT * v = getVertex(graph, sh, ent, rebuild_graph);
    if (v == NULL || (! rebuild_graph && ent->expr == NULL)) return 1; // it is not in the graph yet
    if (v->edges_id == 0) v->edges_id = ++last_edges_id;
    if (! rebuild_graph && e->edges_id == v->edges_id) return 1;
    e->edges_id = v->edges_id;
    return 0;
}


/**
 * \brief Add an edge to a graph
 * \details This function adds an edge in out graph from the vertex "from"
 * to the vertex "to".
 * \return none
 */
void GraphAddEdge(vertexT * from, vertexT * to) {
   if (from == NULL || to == NULL) {
      sc_info("Error while adding edge: either of the vertices do not exist") ;
      return;
   }
   // only a direct edge counts as existing. if "to" can be reached just through other
   // cells, that path would be lost when the formula of any of them changes
   if (GraphEdgeExists(from, to)) return;
   edges_added++;

   edgeT * newEdge = CREATE_NEW(edgeT) ;
   newEdge->connectsTo = to;
   newEdge->next = NULL;
   edgeT * tempEdge = NULL;
   APPEND_TO_LINKLIST(from->edges, newEdge, tempEdge);
   //sc_info("Added the edge from %d %d to %d %d", from->row, from->col, to->row, to->col) ;

   // BACK APPEND
   newEdge = CREATE_NEW(edgeT) ;
   newEdge->connectsTo = from;
   newEdge->next = NULL;
   tempEdge = NULL;
   APPEND_TO_LINKLIST(to->back_edges, newEdge, tempEdge);
   //sc_info("Added BACK reference from %d %d to %d %d", to->row, to->col, from->row, from->col) ;
   return;
}


/**
 * \brief Start a new walk: no vertex is visited yet
 * \details Clearing "visited" in all the vertices would take most of the time if just a few of them are visited later.
 * So visited has the number of the last walk that went through the vertex: the ones of previous walks do not count.
 * \param[in] eval_visited 1 to clear eval_visited in all the vertices instead. it is used when evaluating all of them
 * \return none
 */
void markAllVerticesNotVisited (int eval_visited) {
   if (! eval_visited && ++current_walk != 0) return;

   // the number of the walk went back to 0, which is the one of a new vertex
   if (! eval_visited) current_walk = 1;
   vertexT * temp = graph->vertices;
   while (temp != NULL) {
      if (eval_visited) temp->eval_visited = 0;
      else temp->visited = 0;
      temp = temp->next;
   }
   return;
}


/**
 * \brief Prints vertices
 * \return none
 */
void print_vertexs() {
   char det[BUFFERSIZE] = "";
   if (graph == NULL) {
       strcpy(det, "Graph is empty");
       ui_show_text((char *) &det);
       return;
   }
   vertexT * temp = graph->vertices;
   edgeT * etemp;
   det[0]='\0';
   int msg_size = BUFFERSIZE;
   char * msg = (char *) malloc(msg_size);
   msg[0]='\0';
   strcpy(msg, "Content of graph:\n");

   while (temp != NULL) {
      sprintf(det + strlen(det), "sheet:{%s} vertex: %d %d vis:%d eval_vis:%d\n", temp->sheet->name, temp->ent->row, temp->ent->col, temp->visited == current_walk, temp->eval_visited);
      etemp = temp->edges;

      /* check not overflow msg size. if so, just realloc. */
      if (strlen(det) + strlen(msg) > msg_size) {
          //sc_debug("realloc"),
          msg_size += BUFFERSIZE;
          msg = (char *) realloc(msg, msg_size);
      }
      sprintf(msg + strlen(msg), "%s", det);
      det[0]='\0';
      /**/
      while (etemp != NULL) {
          sprintf(det + strlen(det), "    \\-> depends on the following ents: {%s} %d %d\n", etemp->connectsTo->sheet->name, etemp->connectsTo->ent->row, etemp->connectsTo->ent->col);
          etemp = etemp->next;

          /* check not overflow msg size. if so, just realloc. */
          if (strlen(det) + strlen(msg) > msg_size) {
              msg_size += BUFFERSIZE;
              msg = (char *) realloc(msg, msg_size);
          }
          sprintf(msg + strlen(msg), "%s", det);
          det[0]='\0';
          /**/
      }
      etemp = temp->back_edges;
      while (etemp != NULL) {
          sprintf(det + strlen(det), "(back_edges) edges that depend on that ent: \\-> {%s} %d %d\n", etemp->connectsTo->sheet->name, etemp->connectsTo->ent->row, etemp->connectsTo->ent->col);
          etemp = etemp->next;

          /* check not overflow msg size. if so, just realloc. */
          if (strlen(det) + strlen(msg) > msg_size) {
              msg_size += BUFFERSIZE;
              msg = (char *) realloc(msg, msg_size);
          }
          sprintf(msg + strlen(msg), "%s", det);
          det[0]='\0';
          /**/
      }
      temp = temp->next;
   }
   ui_show_text((char *) msg);
   free(msg);
   return;
}


/**
 * \brief Destroy a vertex
 *
 * \details This function frees the memory of vertex's edges. This also
 * frees the vertex itself, but only if it has no back_dependences. The
 * only parameter is an int pointer.
 *
 * \param[in] ent
 *
 * \return none
 */
void destroy_vertex(struct sheet * sh, struct ent * ent) {
   if (graph == NULL || ent == NULL) return;
   graph_changes++;
   //sc_debug("destroying vertex %d %d", ent->row, ent->col);

   vertexT * v_prev, * v_cur = graph->vertices;

   // if is in the middle of the list
   if (v_cur->ent->row != ent->row || v_cur->ent->col != ent->col || v_cur->sheet != sh) {
       if (v_cur->ent == NULL) sc_error("ERROR destroying vertex");
       v_prev = v_cur;
       v_cur = v_cur->next;
       //while (v_cur != NULL && (v_cur->ent->row < ent->row || (v_cur->ent->row == ent->row && v_cur->ent->col <= ent->col))) {
       while (v_cur != NULL) {
           if (v_cur->ent->row == ent->row && v_cur->ent->col == ent->col && v_cur->sheet == sh) break;
           v_prev = v_cur;
           v_cur = v_cur->next;
       }
       if (v_cur->ent->row != ent->row || v_cur->ent->col != ent->col || v_cur->sheet != sh) {
           sc_error("Error while destroying a vertex. Vertex not found! Please rebuild graph");
           return;
       }
       v_prev->next = v_cur->next;
   }

   /*FIXME
   // for each edge in back_edges, we look for the reference to the vertex we are deleting, and we erase it!
   edgeT * e2 = v_cur->back_edges;
   while (e2 != NULL) {
    //   sc_debug("back_edge: we follow %d %d", e2->connectsTo->ent->row, e2->connectsTo->ent->col);
       delete_reference(v_cur, e2->connectsTo, 0);
       e2 = e2->next;
   }*/

   // for each edge in edges, we look for the reference to the vertex we are deleting, and we erase it!
   edgeT * e = v_cur->edges;
   if (v_cur->back_edges == NULL)
       while (e != NULL && v_cur->back_edges == NULL) {
           // sc_debug("edge: we follow %d %d", e->connectsTo->ent->row, e->connectsTo->ent->col);
           delete_reference(v_cur, e->connectsTo, 1);

           // delete vertex only if it end up having no edges, no expression, no value, no label....
           if (e->connectsTo->edges == NULL && e->connectsTo->back_edges == NULL && !e->connectsTo->ent->expr && !(e->connectsTo->ent->flags & is_valid) && ! e->connectsTo->ent->label)
               destroy_vertex(e->connectsTo->sheet, e->connectsTo->ent);
           //     WARNING: an orphan vertex now represents an ent that has an enode that's
           //     need to be evaluated, but do not depends on another cell.
           e = e->next;
       }

   destroy_list_edges(v_cur->edges);
   v_cur->edges = NULL;

   destroy_list_edges(v_cur->back_edges);
   v_cur->back_edges = NULL;
   remove_vertex_shortcuts(graph, v_cur);

   // if vertex to free was the first one..
   if (graph->vertices && graph->vertices->ent->row == ent->row && graph->vertices->ent->col == ent->col && graph->vertices->sheet == sh)
       graph->vertices = v_cur->next;

   free(v_cur);
   return;
}


/**
 * \brief TODO Write brief function description
 *
 * \details For each edge in edges, we look for the references to the
 * vertex we are deleting and we erase it!
 *
 * \details v_cur is the reference.
 *
 * \details If back_reference is set, the delete is done over the
 * back_edges list. If not, it is done over edges list.
 *
 * \param[in] v_cur
 * \param[in] tc
 * \param[in] back_reference
 *
 * \return none
 */
void delete_reference(vertexT * v_cur, vertexT * vc, int back_reference) {
    if (v_cur == NULL || vc == NULL) return;
    //sc_debug("we follow %d %d", vc->ent->row, vc->ent->col);

    // If v_cur is in the first position of back_edge list of vc
    if (back_reference && vc->back_edges->connectsTo == v_cur) {
        edgeT * e_cur = vc->back_edges;
        vc->back_edges = e_cur->next;
        free(e_cur);
        return;
    // If v_cur is in the first position of edge list of vc
    } else if (! back_reference && vc->edges->connectsTo == v_cur) {
        edgeT * e_cur = vc->edges;
        vc->edges = e_cur->next;
        free(e_cur);
        return;
    }

    // If v_cur is not in the first position
    edgeT * eb = back_reference ? vc->back_edges : vc->edges;
    edgeT * e_prev = eb;
    edgeT * e_cur = eb->next;
    while (e_cur != NULL && e_cur->connectsTo != v_cur) {
        e_prev = e_cur;
        e_cur = e_cur->next;
    }
    if (e_cur != NULL && e_cur->connectsTo == v_cur) {
        e_prev->next = e_cur->next;
        free(e_cur);
    }
    return;
}


/**
 * \brief Free memory of an edge and its linked edges
 * \return none
 */
void destroy_list_edges(edgeT * e) {
    if (e == NULL) return;
    edgeT * e_next, * e_cur = e;

    while (e_cur != NULL) {
        e_next = e_cur->next;
        e_cur->connectsTo = NULL;
        free(e_cur);
        e_cur = e_next;
    }
    return;
}


/**
 * \brief Free the memory of a graph
 * \param[in] graph
 * \return none
 */
void destroy_graph(graphADT graph) {
    if (graph == NULL) return;

    vertexT * v_next, * v_cur = graph->vertices;
    while (v_cur != NULL) {
        v_next = v_cur->next;
        if (v_cur->edges != NULL) destroy_list_edges(v_cur->edges);
        if (v_cur->back_edges != NULL) destroy_list_edges(v_cur->back_edges);
        free(v_cur);
        v_cur = v_next;
    }
    free(graph);
    return;
}

/**
 * \brief All_vertexs_of_edges_visited
 * \details Used in EvalBottomUp and GraphIsReachable
 * \return int
 */
int All_vertexs_of_edges_visited(struct edgeTag * e, int eval_visited) {
    struct edgeTag * edges = e;
    while (edges != NULL) {
        //sc_debug("1 r:%d c:%d visited:%d", edges->connectsTo->ent->row, edges->connectsTo->ent->col, edges->connectsTo->eval_visited);
        if (eval_visited && ! edges->connectsTo->eval_visited) return 0;
        else if (!eval_visited && edges->connectsTo->visited != current_walk) return 0;
        edges = edges->next;
    }
    return 1;
}


/**
 * \brief Add to deps a vertex and everything that depends on it, dependents first
 * \details A cell is added after all the ones that use it. So going through deps from the last one to the
 * first one, each cell comes after the ones it needs. markAllVerticesNotVisited has to be called before the first call.
 * \return none
 */
static void collect_dependents(vertexT * v) {
   if (v->visited == current_walk) return;
   v->visited = current_walk;

   struct edgeTag * edges;
   for (edges = v->back_edges; edges != NULL; edges = edges->next)
       collect_dependents(edges->connectsTo);

   deps = (struct ent_ptr *) realloc(deps, sizeof(struct ent_ptr) * (++dep_size));
   deps[dep_size-1].vp = lookat(v->sheet, v->ent->row, v->ent->col);
   deps[dep_size-1].sheet = v->sheet; // we should save the sheet associated with the ent as well
   return;
}


/*************************************************************************************************
 * dependency functions
 *************************************************************************************************/
/**
 * \brief ents_that_depends_on()
 * \details get the list of ents that depends on an specific ent
 * it adds the ents in "deps" variable, and reallocs as necessary
 * \param[in] struct sheet * sh
 * \param[in] struct ent * ent
 * \return none
 */
void ents_that_depends_on(struct sheet * sh, struct ent * ent) {
   if (graph == NULL) return;
   vertexT * v = getVertex(graph, sh, ent, 0);
   if (v == NULL || v->visited == current_walk) return;
   v->visited = current_walk;

   int first = dep_size, last;
   struct edgeTag * edges;
   for (edges = v->back_edges; edges != NULL; edges = edges->next)
       collect_dependents(edges->connectsTo);

   // a cell was added after all of those that depend on it. reverse that, so
   // that every cell comes after the ones it needs and can be evaluated in order
   for (last = dep_size - 1; first < last; first++, last--) {
       struct ent_ptr aux = deps[first];
       deps[first] = deps[last];
       deps[last] = aux;
   }
   if (dep_size) deps[0].vf = dep_size; // we always keep size of list in the first position !
   return;
}

/**
 * \brief GraphIsReachable
 * \details This method returns if a vertex called dest is reachable
 * from the vertex called src (if back_dep is set to false). If back_dep
 * is set to true, the relationship is evaluated in the opposite way.
 *
 * \param[in] src
 * \param[out] dest
 * \param[in] back_dep
 *
 * \return 1 true or 0 false
 */
int GraphIsReachable(vertexT * src, vertexT * dest, int back_dep) {
   if (src == dest) {
       return 1;
   } else if (src->visited == current_walk) {
       return 0;
   } else {
       // visit all edges of vertexT * src
       src->visited = current_walk;

       edgeT * tempe;
       if ( ! back_dep )
           tempe = src->edges;
       else
           tempe = src->back_edges;

       while (tempe != NULL) {
          if ( ! GraphIsReachable(tempe->connectsTo, dest, back_dep)) {
             tempe = tempe->next;
          } else {
             return 1;
          }
       }
   }
   return 0;
}

/**
 * \brief ents_that_depends_on_range()
 *
 * \details Checks dependency of a range of ents.
 * Keep the ents references in "deps" lists.
 *
 * \param[in] struct sheet * sh
 * \param[in] r1
 * \param[in] c1
 * \param[in] r2
 * \param[in] c2
 *
 * \return none
 */
void ents_that_depends_on_range(struct sheet * sh, int r1, int c1, int r2, int c2) {
    if (graph == NULL) return;

    int r, c;
    struct ent * p;

    // at this point deps must be NULL
    deps = NULL;
    dep_size = 0;

    for (r = r1; r <= r2; r++) {
        for (c = c1; c <= c2; c++) {
            markAllVerticesNotVisited(0);
            p = *ATBL(sh, sh->tbl, r, c);
            // an empty cell could be used by others: it might have been deleted before
            struct ent pos = { .row = r, .col = c };
            ents_that_depends_on(sh, p ? p : &pos);
        }
    }
    return;
}


/**
 * \brief Add to deps the ents whose expression refers directly to a range
 * \details Not all of them are in the graph: an example is @rows, or the part
 * of an @if that was not evaluated. It has to be called after
 * ents_that_depends_on_range(), and it is needed when the cells of
 * the range are going to be removed from the sheet, since those expressions change.
 * \param[in] struct sheet * sh
 * \param[in] r1
 * \param[in] c1
 * \param[in] r2
 * \param[in] c2
 * \return none
 */
void ents_that_refer_to_range(struct sheet * sh, int r1, int c1, int r2, int c2) {
    struct sheet * s;
    int r, c, i, n = dep_size;
    for (s = session->cur_doc->first_sh; s != NULL; s = s->next)
        for (r = 0; r <= s->maxrow; r++)
            for (c = 0; c <= s->maxcol; c++) {
                struct ent * p = *ATBL(s, s->tbl, r, c);
                if (p == NULL || p->expr == NULL || ! refers_to_range(p->expr, sh, r1, c1, r2, c2)) continue;
                for (i = 0; i < n && deps[i].vp != p; i++);
                if (i < n) continue; // already in the list
                deps = (struct ent_ptr *) realloc(deps, sizeof(struct ent_ptr) * (++dep_size));
                deps[dep_size-1].vp = p;
                deps[dep_size-1].sheet = s;
            }
    if (dep_size) deps[0].vf = dep_size;
    return;
}


/**
 * \brief ents_that_depends_on_list()
 * \details Checks dependency of list of ents.
 *
 * since this is used for pasting yanked ents, on which we may
 * have a difference on rows and columns on which the cells are pasted
 * we take care of it with deltar and deltac
 *
 * \param[in] sh sheet where the ents are pasted, that can be other than the one they were yanked from
 * \param[in] struct ent * (e_ori)
 * \param[in] deltar
 * \param[in] deltac
 * \param[in] transpose: if set, the ents are pasted with rows and columns swapped
 *
 * \return none
 */
void ents_that_depends_on_list(struct sheet * sh, struct ent_ptr * e_ori, int deltar,  int deltac, int transpose) {
    struct ent_ptr * e = e_ori;
    struct ent * p;
    if (graph == NULL || e == NULL) return;

    // at this point deps must be NULL
    deps = NULL;
    dep_size = 0;

    while (e != NULL) {
        int r = (transpose ? e->vp->col : e->vp->row) + deltar;
        int c = (transpose ? e->vp->row : e->vp->col) + deltac;
        checkbounds(sh, &r, &c); // this sheet might be smaller than the one of the yanked ents
        p = *ATBL(sh, sh->tbl, r, c);
        if (p != NULL) {
            markAllVerticesNotVisited(0);
            ents_that_depends_on(sh, p);
        }
        e = e->next;
    }
    return;
}

/**
 * \brief rebuild_graph()
 * \details Rebuild entire graph and eval from top left to bottom right.
 * \return none
 */
void rebuild_graph() {
    struct roman * roman = session->cur_doc;
    struct sheet * sh = roman->first_sh;
    struct ent * p;
    int first, second, fb, gb;

    destroy_graph(graph);
    graph = GraphCreate();

    while (sh != NULL) {
        fb = calc_order == BYROWS ? sh->maxrow : sh->maxcol;
        gb = calc_order == BYROWS ? sh->maxcol : sh->maxrow;
        for (first = 0; first <= fb; first++)
            for (second = 0; second <= gb; second++) {
                p = *ATBL(sh, sh->tbl, calc_order == BYROWS ? first : second, calc_order == BYROWS ? second : first);
                if (p && p->expr) {
                    EvalJustOneVertex(sh, p, 1);
                    //sc_debug("Expr %d %d", p->row, p->col);
                }
            }
        sh = sh->next;
    }
    return;
}

/**
 * \brief Rebuild the entire graph, and eval all the cells in order if autocalc is set
 * \details External commands are run just once
 * \return none
 */
void rebuild_graph_and_eval() {
    int autocalc = get_conf_int("autocalc");
    if (autocalc) hold_external++;
    rebuild_graph();
    if (autocalc) {
        hold_external--;
        EvalAll();
    }
    return;
}


/************************************************************
 * Here we have the depgraph evaluation functions
 * **********************************************************/

/**
 * \brief Eval the entire depgraph
 * \return none
 */
void EvalAll() {
    EvalBottomUp();
    return;
}


/**
 * \brief Check if a cell was evaluated after all the formulas it uses. Used by EvalBottomUp
 * \return 1 if so
 */
static int edges_evaluated(vertexT * v) {
    edgeT * e;
    for (e = v->edges; e != NULL; e = e->next)
        if (! e->connectsTo->eval_visited) {
            struct ent * p = *ATBL(e->connectsTo->sheet, e->connectsTo->sheet->tbl, e->connectsTo->ent->row, e->connectsTo->ent->col);
            if (p && p->expr) return 0;
            e->connectsTo->eval_visited = 1; // it has no formula
        }
    return 1;
}


/**
 * \brief Eval the cell of a vertex if all it needs was already evaluated. Used by EvalBottomUp
 * \return 1 if it was evaluated. 0 if not, or if it has to be done again later
 */
static int eval_if_ready(vertexT * v) {
    if (v->eval_visited || ! All_vertexs_of_edges_visited(v->edges, 1)) return 0;
    struct ent * p = *ATBL(v->sheet, v->sheet->tbl, v->ent->row, v->ent->col);
    v->eval_visited = 1;
    if (p && p->expr) {
        unsigned int edges_before = edges_added, changes = graph_changes;
        EvalJustOneVertex(v->sheet, p, 0);
        // when a condition changes, it could have used a cell that was not evaluated yet. see eval_collected()
        if (edges_before != edges_added && changes == graph_changes && ! edges_evaluated(v)) {
            v->eval_visited = 0;
            return 0;
        }
    }
    return 1;
}


/**
 * \brief Go through the list of vertices, and eval the ones that are ready
 * \param[in] changes value of graph_changes. If it changes when evaluating, this ends
 * \return number of cells that were evaluated
 */
static int eval_pass(unsigned int changes) {
    int done = 0;
    vertexT * v;
    for (v = graph->vertices; v != NULL; v = v->next) {
        done += eval_if_ready(v);
        if (changes != graph_changes) break; // v might not exist anymore
    }
    return done;
}


/**
 * \brief EvalBottomUp the entire dep graph
 * It operates bottom up: a cell is evaluated once all the ones of its edges were evaluated.
 * \details
 *   1. Go once through the list of vertices, and eval the ones that are ready. This is enough for the
 *      cells that depend on others that are before them in the list (A1 = A0, A2 = A1, etc.).
 *   2. For each one of the others, count how many of its edges are pending. When a cell is evaluated,
 *      its back_edges tell who was waiting for it: they have one less pending, and the ones that have
 *      no more are added to a queue, to be evaluated. So the list is not searched again for each cell,
 *      and a chain where each cell depends on the next one (A0 = A1, A1 = A2, etc.) takes the same.
 *   3. Go through the list again until nothing else is evaluated. Usually there is nothing to do here. It
 *      is just in case the graph was changed while evaluating a cell (a Lua script could do it).
 *
 * The cells that are part of a circular reference, or that depend on one of them, are never ready, so
 * they are not evaluated and this ends anyway.
 * \return none
 */
void EvalBottomUp() {
    vertexT * v;
    edgeT * e;
    size_t left = 0, head = 0, tail = 0;
    unsigned int changes = ++graph_changes;

    markAllVerticesNotVisited(1);

    // step 1
    eval_pass(changes);

    // step 2
    if (changes == graph_changes) {
        for (v = graph->vertices; v != NULL; v = v->next) {
            if (v->eval_visited) continue;
            left++;
            v->pending = 0;
            for (e = v->edges; e != NULL; e = e->next)
                if (! e->connectsTo->eval_visited) v->pending++;
        }
        if (! left) return;

        // the vertices whose pending edges got to 0. each one is added once, unless it has to be evaluated again
        size_t size = left;
        vertexT ** queue = (vertexT **) scxmalloc(size * sizeof(vertexT *));
        for (v = graph->vertices; v != NULL; v = v->next)
            if (! v->eval_visited && v->pending == 0) queue[tail++] = v;

        while (head < tail) {
            v = queue[head++];
            int done = eval_if_ready(v);
            if (changes != graph_changes) break; // the ones of the queue might not exist anymore
            if (! done) { // it waits for the cells it started to use
                for (v->pending = 0, e = v->edges; e != NULL; e = e->next)
                    if (! e->connectsTo->eval_visited) v->pending++;
                continue;
            }
            for (e = v->back_edges; e != NULL; e = e->next)
                if (! e->connectsTo->eval_visited && --e->connectsTo->pending == 0) {
                    if (tail == size) queue = (vertexT **) scxrealloc((char *) queue, (size *= 2) * sizeof(vertexT *));
                    queue[tail++] = e->connectsTo;
                }
        }
        scxfree((char *) queue);
    }

    // step 3
    while (eval_pass(graph_changes));

    // the ones that remain are part of a circular reference, or depend on one of them
    for (v = graph->vertices; v != NULL; v = v->next)
        if (! v->eval_visited && v->ent->expr) v->ent->cellerror = CELLERROR;
}


/**
 * \brief Eval what was added to deps with collect_dependents, and free it
 * \details Each cell is evaluated once, and after the ones it needs.
 * \return none
 * If the condition of an \@if changes, the formula could use a cell that it did not use before, and that was
 * not evaluated yet. That is known once it is evaluated, so it is evaluated again later, with what depends on it.
 */
static void eval_collected() {
    int i;
    vertexT * v;
    edgeT * e;

    while (dep_size) {
        struct ent_ptr * list = deps; // a Lua script could use deps
        int size = dep_size, again = 0;
        deps = NULL;
        dep_size = 0;

        for (i = 0; i < size; i++)
            if ((v = getVertex(graph, list[i].sheet, list[i].vp, 0)) != NULL) v->waiting = 1;

        // dependents were added first
        for (i = size - 1; i >= 0; i--) {
            unsigned int before = edges_added;
            if (list[i].vp->expr) EvalJustOneVertex(list[i].sheet, list[i].vp, 0);
            if ((v = getVertex(graph, list[i].sheet, list[i].vp, 0)) == NULL) continue;
            v->waiting = 0;

            // see if it used a cell that is evaluated after it
            if (before == edges_added) continue;
            for (e = v->edges; e != NULL && ! e->connectsTo->waiting; e = e->next);
            if (e != NULL) list[size - ++again] = list[i]; // those positions were already evaluated
        }

        markAllVerticesNotVisited(0);
        for (i = size - again; i < size; i++)
            if ((v = getVertex(graph, list[i].sheet, list[i].vp, 0)) != NULL) collect_dependents(v);
        free(list);
    }
    return;
}


/**
 * \brief Eval a range of cells, and everything that depends on them
 * \details Used when the content of the cells changes: a cell that is edited, FILL, fcopy, + and -, etc.
 * First, all the cells to eval are collected. Then each one is evaluated just once, and after the ones it needs.
 * If not, a formula like \@sum(A0:A999) would be evaluated 1000 times when those cells change.
 * Edges are not updated here: that has to be done before, when the formula of a cell changes.
 * \param[in] sh
 * \param[in] tlrow
 * \param[in] tlcol
 * \param[in] brrow
 * \param[in] brcol
 * \return none
 */
void EvalRange(struct sheet * sh, int tlrow, int tlcol, int brrow, int brcol) {
    if (session->cur_doc->loading || graph == NULL) return;
    int r, c;

    if (deps != NULL) free(deps);
    deps = NULL;
    dep_size = 0;

    markAllVerticesNotVisited(0);
    for (r = tlrow; r <= brrow; r++) {
        for (c = tlcol; c <= brcol; c++) {
            struct ent * e = *ATBL(sh, sh->tbl, r, c);
            struct ent pos = { .row = r, .col = c }; // if the cell was deleted, others could still need it
            vertexT * v = getVertex(graph, sh, e ? e : &pos, 0);
            if (v != NULL) collect_dependents(v);
            else if (e != NULL && e->expr) EvalJustOneVertex(sh, e, 0); // not in the graph: it does not depend on other cells
        }
    }
    eval_collected();
    return;
}


/**
 * \brief Eval the ents of two lists, and everything that depends on them
 * \details Used after undo and redo, with the ents that were added and removed.
 * Each cell is evaluated once, and after the ones it needs.
 * \param[in] added
 * \param[in] removed
 * \return none
 */
void EvalEnts(struct ent_ptr * added, struct ent_ptr * removed) {
    if (graph == NULL) return;
    int i;
    deps = NULL;
    dep_size = 0;

    markAllVerticesNotVisited(0);
    for (i = 0; i < 2; i++) {
        struct ent_ptr * e;
        for (e = i ? removed : added; e != NULL; e = e->next) {
            vertexT * v = getVertex(graph, e->sheet, e->vp, 0); // by position: the cell might not exist now
            if (v != NULL) collect_dependents(v);
        }
    }
    eval_collected();
    return;
}


/**
 * \brief Eval a list of pasted ents, and everything that depends on them
 * \details Each cell is evaluated once, and after the ones it needs.
 * \param[in] sh sheet where the ents were pasted
 * \param[in] e_ori list of yanked ents
 * \param[in] deltar
 * \param[in] deltac
 * \param[in] transpose: if set, the ents were pasted with rows and columns swapped
 * \return none
 */
void EvalList(struct sheet * sh, struct ent_ptr * e_ori, int deltar, int deltac, int transpose) {
    if (graph == NULL) return;

    // deps might be in use by the caller
    struct ent_ptr * e, * deps_bak = deps;
    int dep_size_bak = dep_size;
    deps = NULL;
    dep_size = 0;

    markAllVerticesNotVisited(0);
    for (e = e_ori; e != NULL; e = e->next) {
        int r = (transpose ? e->vp->col : e->vp->row) + deltar;
        int c = (transpose ? e->vp->row : e->vp->col) + deltac;
        checkbounds(sh, &r, &c);
        vertexT * v = getVertex(graph, sh, *ATBL(sh, sh->tbl, r, c), 0);
        if (v != NULL) collect_dependents(v);
    }

    eval_collected();
    deps = deps_bak;
    dep_size = dep_size_bak;
    return;
}


/**
 * \brief Evaluate just one vertex
 * \details The cells that depend on it are not evaluated.
 * \param[in] sh
 * \param[in] p
 * \param[in] rebuild_graph: if set, the edges of the cell are removed and added again. It has to be set
 * if the formula changed. If not set, just the value is calculated
 * \return none
 */
void EvalJustOneVertex(struct sheet * sh, struct ent * p, int rebuild_graph) {
    int i = p->row;
    int j = p->col;

    gmyrow=i; gmycol=j;

    // the errors of a cell that was just entered were already shown
    int held = hold_errors;
    if (p == external_done) hold_errors = 1;

    // the dependencies are added again below, when evaluating the expression
    if (rebuild_graph) GraphRemoveEdges(sh, p);

    if (p->flags & is_strexpr) {
        char * v;
        if (setjmp(fpe_save)) {
            sc_error("Floating point exception %s", v_name(i, j));
            cellerror = CELLERROR;
            v = "";
        } else {
            cellerror = CELLOK;
            v = seval(sh, p, p->expr, rebuild_graph);
        }
        hold_errors = held;
        p->cellerror = cellerror;
        if ( !v && !p->label) /* Everything's fine */
            return;
        if ( !p->label || !v || strcmp(v, p->label) != 0 || cellerror) {
            p->flags |= is_changed;
        }
        if (p->label)
            scxfree(p->label);
        p->label = v;
    } else {
        double v;
        if (setjmp(fpe_save)) {
            sc_error("Floating point exception %s", v_name(i, j));
            cellerror = CELLERROR;
            v = (double) 0.0;
        } else {
            cellerror = CELLOK;
            v = eval(sh, p, p->expr, rebuild_graph);

            if (cellerror == CELLOK && ! isfinite(v))
                cellerror = CELLERROR;
        }
        hold_errors = held;
        if ((cellerror != p->cellerror) || (v != p->v)) {
            p->cellerror = cellerror;
            p->v = v;
            p->flags |= is_changed | is_valid;
            if (( p->trigger  ) && ((p->trigger->flag & TRG_WRITE) == TRG_WRITE))
                do_trigger(p, TRG_WRITE);
        }
    }
}
