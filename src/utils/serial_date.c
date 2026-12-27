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
 * \file serial_date.c
 * \brief Conversion between seconds since epoch and the dates of a spreadsheet
 * \details xls and xlsx files store dates as days in local time.
 */

#include <math.h>
#include <time.h>

#include "../conf.h"
#include "serial_date.h"

/**
 * \brief Offset between local time and UTC, in seconds, at a given moment
 * \details It depends on the moment because of daylight saving time.
 * \param[in] t seconds since epoch
 * \return offset in seconds
 */
static long local_offset_at(time_t t) {
    struct tm l, g;
    if (localtime_r(&t, &l) == NULL || gmtime_r(&t, &g) == NULL) return 0;

    // local time and UTC are never more than one day apart
    int days = l.tm_yday - g.tm_yday;
    if (l.tm_year != g.tm_year) days = l.tm_year > g.tm_year ? 1 : -1;
    return ((days * 24L + l.tm_hour - g.tm_hour) * 60 + l.tm_min - g.tm_min) * 60 + l.tm_sec - g.tm_sec;
}

/**
 * \brief Offset to use for a moment, taking into account the tm_gmtoff setting
 * \details tm_gmtoff has the current offset of the system, unless the user set
 * another one. In that case, the one of the user is used for every date.
 * \param[in] t seconds since epoch
 * \return offset in seconds
 */
long offset_at(time_t t) {
    long conf = get_conf_int("tm_gmtoff");
    return conf == local_offset_at(time(NULL)) ? local_offset_at(t) : conf;
}

/**
 * \brief Convert a local date and time to seconds since epoch
 * \param[in] local seconds from 01/01/1970 00:00 local time
 * \return seconds since epoch
 */
double local_to_epoch(double local) {
    double a = local - offset_at((time_t) floor(local));
    double b = local - offset_at((time_t) floor(a));

    if (fabs(b + offset_at((time_t) floor(b)) - local) < 0.5) return b;
    // the clock was moved forward and that time did not exist (it can be the
    // midnight of a date). use the later one, so we do not go to the previous day
    return a > b ? a : b;
}
