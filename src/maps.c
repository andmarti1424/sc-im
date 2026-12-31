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
 * \file maps.c
 * \author Andrés G. Martinelli <andmarti@gmail.com>
 * \date 2017-07-18
 * \brief file that contain the different functions to support mappings
 */

#include <stdlib.h>
#include <ctype.h>
#include <string.h>
#include "maps.h"
#include "string.h"
#include "macros.h"
#include "color.h"
#include "conf.h"
#include "sc.h"
#include "block.h"
#include "utils/string.h"
#include "cmds/cmds.h"

static map * maps;
static int mapdepth = 0;
int len_maps = 0;


/**
 * \brief Find where the commands of a buffer begin
 * \details Mappings are used just there: in "go", "o" is not a command, even if it is mapped.
 * \param[in] b
 * \param[out] starts 1 for each position where a command can begin. 0 for the others
 * \return none
 */
static void find_command_starts(struct block * b, char * starts) {
    int i, len = get_bufsize(b), begin = 1;
    struct block * cmd = create_buf();

    memset(starts, 0, len);
    for (i = 0; i < len; i++) {
        starts[i] = begin;
        begin = 0;
        addto_buf(cmd, get_bufval(b, i));
        if (curmode == NORMAL_MODE) {
            // what follows is the text of a command or of a cell
            if (get_bufsize(cmd) == 1 && wcschr(L":=<>\\eE", cmd->value) != NULL) break;
            // what follows is the name of a cell, that has no end
            if (get_bufsize(cmd) == 2 && cmd->value == L'g' && cmd->pnext->value == L'o') break;
        }
        if (get_bufsize(cmd) > 3) break; // no command is longer: it will never be one
        if (is_single_command(cmd, COMPLETECMDTIMEOUT)) {
            flush_buf(cmd);
            begin = 1;
        }
    }
    erase_buf(cmd);
}


/**
 * \brief Compare the keys of a mapping with a part of a buffer
 * \param[in] m
 * \param[in] b
 * \param[in] pos position of the buffer
 * \return 1 if all the keys of the mapping are there; -1 if the buffer ends before them; 0 if they are different
 */
static int match_map(map * m, struct block * b, int pos) {
    int i, len = get_bufsize(b), len_in = get_bufsize(m->in);
    if (m->mode != curmode || ! len_in) return 0;
    for (i = 0; i < len_in && pos + i < len; i++)
        if (get_bufval(b, pos + i) != get_bufval(m->in, i)) return 0;
    return i == len_in ? 1 : -1;
}


/**
 * \brief could_be_mapping
 * a buffer may contain a valid command (for instance, just a letter in insert mode)
 * but the end of that buffer may also be the beginning of a mapping
 *
 * \param[in] struct block * (b)
 * \return 0 if false. 1 otherwise
 */

int could_be_mapping(struct block * b) {
    int i, len = get_bufsize(b);
    if (maps == NULL || ! len) return 0;

    char starts[len];
    find_command_starts(b, starts);
    for (i = 0; i < len; i++) {
        map * m;
        if (starts[i])
            for (m = maps; m != NULL; m = m->psig)
                if (match_map(m, b, i)) return 1;
    }
    return 0;
}


/**
 * \brief replace_maps() inside a struct block * list.
 * \details If there are many mappings for the keys of the buffer, the one that begins first is used, and then
 * the longest one. So the order in which they were defined does not matter.
 * \param[in] b
 * \return r
 * return 0 when no mapping replaced
 * return -1 when recursive mapping was detected
 * return 1 when no recursive mapping was applied
 * return 2 when recursive mapping was applied
 */
int replace_maps (struct block * b) {
    int i, len = get_bufsize(b);
    map * m, * found = NULL;

    if (++mapdepth == 1000) {
        sc_error("recursive mapping");
        flush_buf(b);
        mapdepth = 0;
        return 0;
    }
    char starts[len + 1];
    if (maps != NULL && len) find_command_starts(b, starts);
    for (i = 0; maps != NULL && i < len; i++) {
        if (! starts[i]) continue;
        for (m = maps; m != NULL; m = m->psig)
            if (match_map(m, b, i) == 1 && (found == NULL || get_bufsize(m->in) > get_bufsize(found->in))) found = m;
        if (found != NULL) break;
    }
    if (found == NULL || ! found->recursive) mapdepth = 0; // it ends here
    if (found == NULL) return 0;

    // replace its keys
    int k, len_in = get_bufsize(found->in), len_out = get_bufsize(found->out);
    struct block * old = create_buf();
    for (k = 0; k < len; k++) addto_buf(old, get_bufval(b, k));
    flush_buf(b);
    for (k = 0; k < i; k++) addto_buf(b, get_bufval(old, k));
    for (k = 0; k < len_out; k++) {
        int value = get_bufval(found->out, k);
        if (value == '\\' && k + 1 < len_out && get_bufval(found->out, k + 1) == '"') continue; // \" is a quote
        addto_buf(b, value);
    }
    for (k = i + len_in; k < len; k++) addto_buf(b, get_bufval(old, k));
    erase_buf(old);

    if (found->recursive) { replace_maps(b); return 2; } // recursive mapping here!
    return 1;
}

/**
 * \brief Create list of blocks based on map strings
 * \param[in] str
 * \return buffer
 */

struct block * get_mapbuf_str (char * str) {

    struct block * buffer = create_buf();
    unsigned short i, j;
    unsigned short is_specialkey = 0;
    char sk[MAXSC+1];
    sk[0] = '\0';
    const size_t size = strlen(str) + 1;
    wchar_t wc[BUFFERSIZE] = { L'\0' };
    size_t result = mbstowcs(wc, str, size);
    if (result == (size_t)-1 ) return buffer;
    unsigned short l = wcslen(wc);

    for (i=0; i<l; i++) {
        // handle simple < and > mappings
        if (str[i] == '\\' && i+1 < l && i+2 < l && str[i+1] == '\\' &&
        (str[i+2] == '<' || str[i+2] == '>')) {
           addto_buf(buffer, (wint_t) wc[i+2]);
           i += 2;

        // Add special keys
        } else if (str[i] == '<' && !(i>0 && str[i-1] == '\\')) {
           is_specialkey = 1;

        } else if (str[i] == '>' && !(i>0 && str[i-1] == '\\')) {
           is_specialkey = 0;
           if (! strcasecmp(sk, "CR"))                                  // CR - ENTER key
               addto_buf(buffer, OKEY_ENTER);
           else if (! strcasecmp(sk, "ESC"))                            // ESC
               addto_buf(buffer, OKEY_ESC);
           else if (! strcasecmp(sk, "TAB"))                            // TAB
               addto_buf(buffer, OKEY_TAB);
           else if (! strcasecmp(sk, "SPACE"))                          // SPACE
               addto_buf(buffer, OKEY_SPACE);
           else if (! strcasecmp(sk, "LEFT"))                           // LEFT
               addto_buf(buffer, OKEY_LEFT);
           else if (! strcasecmp(sk, "RIGHT"))                          // RIGHT
               addto_buf(buffer, OKEY_RIGHT);
           else if (! strcasecmp(sk, "DOWN"))                           // DOWN
               addto_buf(buffer, OKEY_DOWN);
           else if (! strcasecmp(sk, "UP"))                             // UP
               addto_buf(buffer, OKEY_UP);
           else if (! strcasecmp(sk, "DEL"))                            // DEL
               addto_buf(buffer, OKEY_DEL);
           else if (! strcasecmp(sk, "BS"))                             // BS
               addto_buf(buffer, OKEY_BS);
           else if (! strcasecmp(sk, "HOME"))                           // HOME
               addto_buf(buffer, OKEY_HOME);
           else if (! strcasecmp(sk, "END"))                            // END
               addto_buf(buffer, OKEY_END);
           else if (! strcasecmp(sk, "PGDOWN"))                         // PGDOWN
               addto_buf(buffer, OKEY_PGDOWN);
           else if (! strcasecmp(sk, "PGUP"))                           // PGUP
               addto_buf(buffer, OKEY_PGUP);
           else if (! strncmp(sk, "C-", 2) && strlen(sk) == 3           // C-X
                    && ( (sk[2] > 64 && sk[2] < 91) || (sk[2] > 96 && sk[2] < 123)) )
               addto_buf(buffer, ctl(tolower(sk[2])));

           sk[0]='\0';

        } else if (is_specialkey && strlen(sk) < MAXSC-1) {
           add_char(sk, str[i], strlen(sk));

        // Add some other characters
        } else {
                addto_buf(buffer, (wint_t) wc[i]);
        }
    }

    // If the buffer lacks the trailing '>', insert it
    if (is_specialkey && i == l) {
        j = strlen(sk);
        addto_buf(buffer, '<');
        for (i=0; i<j; i++) addto_buf(buffer, (int) str[l-j+i]);
    }
    return buffer;
}

/**
 * \brief Remove mappings and free corresponding memory
 * \return none
 */

void del_maps () {
    map * m = maps;
    map * e = m;
    while (m != NULL) {
        e = m->psig;
        erase_buf(m->out);
        erase_buf(m->in);
        free(m);
        m = e;
    }
    return;
}

/**
 * \brief Removes the last mapping of the current session
 * \return none
 */

map * get_last_map() {
    map * m = maps;
    map * e = m;

    while (m != NULL) {
        e = m;
        m = m->psig;
    }
    return e;
}

/**
 * \brief Returns the position of a mapping for some mode if it already exists, -1 otherwise
 *
 * \param[in] in
 * \param[in] mode
 *
 * \return position of a mapping for some mode if it already exists; -1 otherwise
 */

int exists_map(char * in, int mode) {
    map * m = maps;
    char str_in[MAXMAPITEM] = "";
    int pos = -1;

    while (m != NULL) {
        pos++;
        get_mapstr_buf(m->in, str_in);
        if ( ! strcmp(in, str_in) && m->mode == mode) {
            return pos;
        }
        m = m->psig;
    }
    return -1;
}

/**
 * \brief Amend a mapping to the current session
 *
 * \param[in] in
 * \param[in] out
 * \param[in] mode
 * \param[in] recursive
 *
 * \return none
 */

void add_map(char * in, char * out, int mode, short recursive) {
    map * m;

    // If the mapping already exists, replace its content, saving it position
    int exists = exists_map(in, mode);
    if (exists == -1) {
        m = (map *) malloc (sizeof(map));
    } else {
        m = maps;
        while (exists--) m = m->psig;
        erase_buf(m->in);
        erase_buf(m->out);
        exists = TRUE;
    }

    m->out = (struct block *) get_mapbuf_str(out);
    m->in = (struct block *) get_mapbuf_str(in);
    m->mode = mode;
    m->recursive = recursive;

    if (exists == TRUE) return; // in case a map was updated and not created!

// Insert at the beginning
//    m->psig = maps == NULL ? NULL : maps;
//    maps = m;

    // Insert at the end
    m->psig= NULL;

    if (maps == NULL) maps = m;
    else
        ((map *) get_last_map())->psig = m;

    len_maps++;

    return;
}

/**
 * \brief Remove a mapping from a specific MODE
 *
 * \param[in] in
 * \param[in] mode
 *
 * \return none
 */

void del_map(char * in, int mode) {
    map * ant;
    map * m = maps;

    if (m == NULL) return;

    // If the node is the fist one
    char strin [MAXSC * get_bufsize(m->in)];
    get_mapstr_buf(m->in, strin);
    if ( ! strcmp(in, strin) && mode == m->mode) {
        maps = m->psig;
        erase_buf(m->out);
        erase_buf(m->in);
        free(m);
        len_maps--;
        return;
    }

    // If the node is in the middle or at the end
    ant = m;
    m = m->psig;
    while (m != NULL) {
        char strin [MAXSC * get_bufsize(m->in)];
        get_mapstr_buf(m->in, strin);
        if ( ! strcmp(in, strin) && mode == m->mode) {
            ant->psig = m->psig;
            erase_buf(m->out);
            erase_buf(m->in);
            free(m);
            m = ant->psig;
            len_maps--;
            return;
        }
        ant = m;
        m = m->psig;
    }
    return;
}

/**
 * \brief Translate a block into a string
 *
 * \details Translate a block in to a string. Special characters
 * are in the <CR> form.
 *
 * \param[in] b
 * \param[in] str
 *
 * \return none
 */

void get_mapstr_buf (struct block * b, char * str) {
    struct block * a = b;
    int i, len = get_bufsize(a);

    str[0]='\0';
    for (i=0; i < len; i++) {
        if (a->value == OKEY_ENTER) {
            strcat(str, "<CR>");                                 // CR - ENTER
        } else if (a->value == OKEY_TAB) {
            strcat(str, "<TAB>");                                // TAB
        } else if (a->value == OKEY_SPACE) {
            strcat(str, "<SPACE>");                              // SPACE
        } else if (a->value == OKEY_LEFT) {
            strcat(str, "<LEFT>");                               // LEFT
        } else if (a->value == OKEY_RIGHT) {
            strcat(str, "<RIGHT>");                              // RIGHT
        } else if (a->value == OKEY_DOWN) {
            strcat(str, "<DOWN>");                               // DOWN
        } else if (a->value == OKEY_UP) {
            strcat(str, "<UP>");                                 // UP
        } else if (a->value == OKEY_DEL) {
            strcat(str, "<DEL>");                                // DEL
        } else if (a->value == OKEY_BS || a->value == OKEY_BS2) {
            strcat(str, "<BS>");                                 // BS
        } else if (a->value == OKEY_HOME) {
            strcat(str, "<HOME>");                               // HOME
        } else if (a->value == OKEY_END) {
            strcat(str, "<END>");                                // END
        } else if (a->value == OKEY_PGDOWN) {
            strcat(str, "<PGDOWN>");                             // PGDOWN
        } else if (a->value == OKEY_PGUP) {
            strcat(str, "<PGUP>");                               // PGUP
        } else if (a->value == OKEY_ESC) {
            strcat(str, "<ESC>");                                // ESC
        } else if (sc_isprint(a->value)) {
            sprintf(str + strlen(str), "%lc", a->value);         // ISPRINT
        } else if ( a->value == (uncl(a->value) & 0x1f)) {
            sprintf(str + strlen(str), "<C-%c>", uncl(a->value));// C-x
        }
        a = a->pnext;
    }
    return;
}

// Save mapping's details in a char*
/**
 * \brief Save mapping's details in a char*
 * \param[in] salida
 * \return none
 */

void get_mappings(char * salida) {
   salida[0]='\0';
   if (maps == NULL) return;
   char min[MAXMAPITEM] = "";
   char mout[MAXMAPITEM] = "";
   char nore[5] = "";

   char mode = '\0';
   int i = 0;
   map * m = maps;

   while (m != NULL) {
       i++;
       nore[0] = '\0';
       switch (m->mode) {
            case NORMAL_MODE:
                mode = 'n';
                break;

            case INSERT_MODE:
                mode = 'i';
                break;

            case VISUAL_MODE:
                mode = 'v';
                break;

            case COMMAND_MODE:
                mode = 'c';
                break;
       }
       get_mapstr_buf(m->in, min);
       get_mapstr_buf(m->out, mout);
       if (!m->recursive) strcpy(nore, "nore");
       sprintf(salida + strlen(salida), "%3d + %c%smap \"%s\" = \"%s\"\n", i, mode, nore, min, mout);
       m = m->psig;
   }
   return;
}
