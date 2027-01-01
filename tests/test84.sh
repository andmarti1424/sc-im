#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# dates that are entered as a text, and how they are shown. Issue #769. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test84

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

export LC_ALL=C.UTF-8
FEATURES=$(../src/sc-im --version 2>&1)

# the configuration of this test
export XDG_CONFIG_HOME=${NAME}_conf
clean() { rm -rf ${NAME}_conf ${NAME}_in* ${NAME}_out*; }
clean
mkdir -p $XDG_CONFIG_HOME/sc-im

if [ "$1" == "keep-vallog" ]; then KEEP=$1; fi

# $1 "curses" if the interface was used: ncurses itself has blocks "possibly lost"
check_vallog() {
    #we check valgrind log
    assert_iffound_notcond ${NAME}_vallog "definitely lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "indirectly lost.*bytes" "0 bytes"
    [ "$1" == "curses" ] || assert_iffound_notcond ${NAME}_vallog "possibly lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "Uninitialised value was created by a heap allocation"
    assert_iffound_notcond ${NAME}_vallog "Conditional jump or move depends on uninitialised value"
    assert_iffound_notcond ${NAME}_vallog "Invalid read of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid write of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid free() / delete"
    if [ "$KEEP" != "keep-vallog" ];then
        rm ${NAME}_vallog
    fi
}
# $1 file. $2 commands. Without the interface
run() {
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload <<< "$(echo -e "$2")" 2>&1 | grep -v '^$\|Interp\|Writing file\|^Change: \|^Config variable\|^loading line' || true
}

# $1 file. $2 keys, separated by a space. With the interface, in a terminal that can change its colors
keys() {
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm-256color"
    os.environ["LC_ALL"] = "C.UTF-8"
    os.execvp(sys.argv[2], sys.argv[2:])
keys = [k.encode().decode("unicode_escape").encode("latin1") for k in sys.argv[1].split(" ")]
out, limit = b"", time.time() + 40
while time.time() < limit:
    if not select.select([fd], [], [], 0.5)[0]:
        if keys and (b"NORMAL" in out or b"Warning" in out): os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)
sys.stdout.buffer.write(out)' "$2" $(eval echo $VALGRIND_CMD) ../src/sc-im "$1" --nodebug
}



F=${NAME}_in.sc
O=${NAME}_out.sc
export TZ=UTC
# the C locale is used: its format is %m/%d/%y. the names of the months are the ones in english
export LC_ALL=C
# seconds of a date. it does not depend on sc-im
secs() { date -u -d "$1" +%s; }
MSG='is not a date (%m/%d/%y). Nothing changed'

### a text entered in a cell that has a date is read with the format of the locale. if it is not one, with the format
### of the cell if it has a year and the name of the month, or a year and a month but not a day. so there is no confusion
# $1 format of the cell. $2 text. $3 date, or nothing if it is not one
entered() {
    printf 'let A0 = %s\nfmt A0 "d%s"\n' $(secs 2022-11-01) "$1" > $F
    CMD="RIGHTSTRING A0=\"$2\"\nGETNUM A0"
    if [ -n "$3" ]; then assert 'run $F "$CMD"'            "$(secs "$3")"
    else assert 'run $F "$CMD"'                            "A0: $2 $MSG\n$(secs 2022-11-01)"; fi
    check_vallog
}
# the ones of the issue
entered '%b %Y'         'Dec 2022'          '2022-12-01'
entered '%b %Y'         'Jan 2022'          '2022-01-01'
entered '%B %Y'         'December 2022'     '2022-12-01'
entered '%b %Y'         '12/15/22'          '2022-12-15'
entered '%b %Y'         '12/15/2022'        '2022-12-15'
entered '%b %Y'         'december 2022'     '2022-12-01'
entered '%b %y'         'Dec 22'            '2022-12-01'
entered '%d %b %Y'      '05 Mar 2020'       '2020-03-05'
entered '%-d %b %Y'     '5 Mar 2020'        '2020-03-05'
entered '%b %d, %Y'     'Mar 5, 2020'       '2020-03-05'
entered '%m/%Y'         '12/2022'           '2022-12-01'
entered '%Y-%m'         '2022-12'           '2022-12-01'
# not dates
entered '%b %Y'         'Foo 2022'          ''
entered '%b %Y'         '2022'              ''
entered '%d %b %Y'      '30 Feb 2020'       ''
entered '%m/%Y'         '13/2022'           ''
# with a day and the month as a number it could be confused, so it is not used: 05/03 is May 3 in this locale
entered '%d/%m/%Y'      '05/03/2020'        '2020-05-03'
entered '%d/%m/%Y'      '25/03/2020'        ''
# without a year it is not known which one it is
entered '%d %b'         '05 Mar'            ''
entered '%H:%M'         '10:30'             ''
for loc in $(locale -a | grep -i '^es_AR.utf-*8$'); do
    printf 'let A0 = %s\nfmt A0 "d%%b %%Y"\n' $(secs 2022-11-01) > $F
    assert "LC_ALL=$loc "'run $F "RIGHTSTRING A0=\"dic 2022\"\nGETNUM A0\nRIGHTSTRING A0=\"12/02/2022\"\nGETNUM A0"'  "$(secs 2022-12-01)\n$(secs 2022-02-12)"
    check_vallog
done

### C-d. it also reads other dates that cannot be confused
# $1 text. $2 date, or nothing if it is not one. $3 format that the cell has then
converted() {
    printf 'leftstring A0 = "%s"\ngoto A0\n' "$1" > $F
    rm -f $O
    [ -n "$2" ] && E="let A0 = $(secs "$2")\nfmt A0 \"d${3:-%m/%d/%y}\"" || E=''
    assert 'keys $F "\x04 :w!\x20$O\r :q!\r" > /dev/null; grep "^let\|^fmt" $O'  "$E"
    check_vallog curses
    # the text is kept, so it can be edited
    assert 'grep "^leftstring" $O'                         "leftstring A0 = \"$1\""
}
converted '3/1/20'          '2020-03-01'
converted '03/01/2020'      '2020-03-01'
# the ones of the issue
converted '01 Mar 2020'     '2020-03-01'
converted '2022/11/1'       '2022-11-01'
converted '2022-11-01'      '2022-11-01'
converted '1 March 2020'    '2020-03-01'
converted '01-Mar-2020'     '2020-03-01'
converted '1 Mar 20'        '2020-03-01'
converted 'Mar 1, 2020'     '2020-03-01'
converted 'March 1 2020'    '2020-03-01'
# there is no day, so it is not shown
converted 'Mar 2020'        '2020-03-01'    '%b %Y'
converted 'March 2020'      '2020-03-01'    '%b %Y'
# not dates, or not clear
converted 'hello'           ''
converted '30 Feb 2020'     ''
converted '2022-13-01'      ''
converted '25/12/20'        ''
converted '22-11-01'        ''
converted 'Mar 20'          ''
converted '2020'            ''
converted '01 Mar 2020 x'   ''

### :datefmt just reads the format that it receives
printf 'leftstring A0 = "01 Mar 2020"\nleftstring A1 = "Mar 2020"\n' > $F
assert 'run $F "DATEFMT A0 \"%d/%m/%Y\"\nGETNUM A0\nDATEFMT A1 \"%b %Y\"\nGETNUM A1"'  "A0: 01 Mar 2020 is not a date (%d/%m/%Y). Nothing changed\n$(secs 2020-03-01)"
check_vallog

### the date is shown in the header, with its time if it has one
# $1 value. $2 format. $3 what is shown
header() {
    printf 'let A0 = %s\nfmt A0 "%s"\ngoto A0\n' "$1" "$2" > $F
    SHOWN=$3
    assert 'keys $F ":q!\r" | grep -aqF "$SHOWN" && echo shown'  'shown'
    check_vallog curses
}
header $(secs 2022-11-01)               'd%b %Y'        '[2022-11-01]'
header $(secs '2022-11-01 10:30')       'd%d/%m/%y'     '[2022-11-01 10:30]'
header $(secs '2022-11-01 10:30:05')    'd%H'           '[2022-11-01 10:30:05]'
header -86400                           'd%Y'           '[1969-12-31]'
# the ones that are not a date
header 1667260800                       '#,##0'         '[1667260800]'
header 1e30                             'd%Y'           '[1e+30]'

### messages of the commands that were ignored, or that showed just ****. nothing is changed
# $1 command. $2 message
ignored() {
    printf 'let A0 = %s\nleftstring A0 = "1/11/22"\nfmt A0 "d%%d"\ngoto A0\n' $(secs 2022-11-01) > $F
    KEY=":${1// /\\x20}\r"; SHOWN=$2
    rm -f $O
    assert 'keys $F "$KEY :w!\x20$O\r :q!\r" | grep -aqF "$SHOWN" && echo shown; grep "^let\|^fmt" $O'  "shown\nlet A0 = $(secs 2022-11-01)\nfmt A0 \"d%d\""
    check_vallog curses
}
ignored 'format "%B %Y"'    'Date formats start with "d": "d%B %Y". Nothing changed'
ignored 'format %B %Y'      'The format has to be between quotes: "d%B %Y". Nothing changed'
ignored 'datefmt %B %Y'     'The format has to be between quotes: "%B %Y". Nothing changed'
# these ones are right
# $1 command. $2 format that the cell has then
right() {
    printf 'let A0 = %s\nleftstring A0 = "1/11/22"\nfmt A0 "d%%d"\ngoto A0\n' $(secs 2022-01-11) > $F
    KEY=":${1// /\\x20}\r"
    rm -f $O
    assert 'keys $F "$KEY :w!\x20$O\r :q!\r" > /dev/null; grep "^let\|^fmt" $O'  "let A0 = $(secs 2022-01-11)\nfmt A0 \"$2\""
    check_vallog curses
}
right 'format "d%B %Y"'     'd%B %Y'
right 'format "0.00%"'      '0.00%'
right 'format "#%"'         '#%'
right 'datefmt "%m/%d/%y"'  'd%m/%d/%y'
# a file that has that format is not changed
printf 'let A0 = 5\nfmt A0 "%%B %%Y"\n' > $F
assert 'run $F "EXECUTE \"w! $O\"" > /dev/null; grep ^fmt $O'  'fmt A0 "%B %Y"'
check_vallog

clean
assert_end ${NAME}
