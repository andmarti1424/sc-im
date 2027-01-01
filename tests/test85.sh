#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# numbers with symbols that have more than one byte, as the ones of some currencies. Issue #891. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test85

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
O=${NAME}_out
export TZ=UTC
# each symbol uses one column in the screen, as $, and the sheep two of them, no matter how many bytes they have

# $1 commands of the sheet. $2 options. $3 output
txt() {
    printf '%s\n' "$1" > $F
    OPT=$2
    assert 'run "$F $OPT --export_txt" ""'                 "$3"
    check_vallog
}
# $1 number. $2 its format
cell() { echo "let A0 = $1
fmt A0 \"$2\"
let B0 = 1"; }

### numbers are aligned to the right
txt "$(cell 100 '$0.00')"           ''  '   $100.00      1.00'
txt "$(cell 100 '¥0.00')"           ''  '   ¥100.00      1.00'
txt "$(cell 100 '€0.00')"           ''  '   €100.00      1.00'
txt "$(cell 100 '🐑0.00')"          ''  '  🐑100.00      1.00'
txt "$(cell 100 '0.00 €')"          ''  '  100.00 €      1.00'
txt "$(cell 100 '0.00 Kč')"         ''  ' 100.00 Kč      1.00'
txt "$(cell -5 '€0.00;(€0.00)')"    ''  '   (€5.00)      1.00'
# the ones that have just the width of the column are shown, and the ones that have one more are not
txt "$(cell 12345 '$#,##0.00')"     ''  '$12,345.00      1.00'
txt "$(cell 12345 '€#,##0.00')"     ''  '€12,345.00      1.00'
txt "$(cell 1234 '🐑0,000.00')"     ''  '🐑1,234.00      1.00'
txt "$(cell 123456 '€#,##0.00')"    ''  '**********      1.00'
txt "$(cell 12345 '🐑#,##0.00')"    ''  '**********      1.00'
txt "$(cell 100 '€€€€0.00')"        ''  '€€€€100.00      1.00'
# cut, from the left. half of a symbol cannot be shown
txt "$(cell 123456 '$#,##0.00')"    '--truncate'  '123,456.00      1.00'
txt "$(cell 123456 '€#,##0.00')"    '--truncate'  '123,456.00      1.00'
txt "$(cell 123456 '€€#,##0.00')"   '--truncate'  '123,456.00      1.00'
txt "$(cell 12345 '€€€#,##0.00')"   '--truncate'  '€12,345.00      1.00'
txt "$(cell 12345 '🐑#,##0.00')"    '--truncate'  ' 12,345.00      1.00'
# the same with dates. it does not depend on the language of the user
txt "$(cell 1640995200 'd%d ñ %m')"  ''  '   01 ñ 01      1.00'
# other formats
cell 100 '€0.00' > $F
assert 'run "$F --export_mkd" "" | head -1'                '|    €100.00 |       1.00 |'
check_vallog

### clipboard. it has the same as with $
# $1 commands, with $ as symbol. $2 options
clipboard() {
    OPT=$2
    for s in '$' '€' '¥'; do
        printf '%s\n' "${1//$/$s}" > $F
        rm -f $O
        run "$F $OPT --default_copy_to_clipboard_cmd='cat > $O <'" 'GOTO A0:B2 A0\nEXECUTE "ccopy"\nCCOPY A0:B2' > /dev/null
        check_vallog
        [ "$s" == '$' ] && cp $O ${O}_dollar
        assert "grep -c 'cd.*[$s]5.00' $O"                           '1'
        assert "sed 's/[$s]/\$/g' $O | cmp - ${O}_dollar && echo same"  'same'
    done
}
SHEET='let A0 = 100
fmt A0 "$0.00"
let B0 = 1
let A1 = 12345
fmt A1 "$#,##0.00"
leftstring A2 = "ab\ncd"
let A2 = 5
fmt A2 "$0.00"
format 2 3
let B2 = 1'
clipboard "$SHEET"
clipboard "$SHEET" '--copy_to_clipboard_wysiwyg'
clipboard "$SHEET" '--copy_to_clipboard_delimited_tab'

### the width is the one of the number as it is shown
# $1 number. $2 format. $3 width. $4 other commands
fit() {
    printf '%s\n%s\ngoto A0\n' "$(cell "$1" "$2")" "$4" > $F
    rm -f $O.sc
    E="format A $3 2 0"
    [ "$3" == 10 ] && E='' # by default
    assert 'keys $F "aa :w!\x20$O.sc\r :q!\r" > /dev/null; grep "^format A " $O.sc'  "$E"
    check_vallog curses
}
fit 1234567     '$#,##0.00'         13
fit 1234567     '€#,##0.00'         13
fit 1234567     '🐑#,##0.00'        14
fit 1234567     '#,##0.00 Kč'       15
fit -123456789  '#,##0;(#,##0)'     13
fit 1234567890123 '0.0E+00'         10
fit 0.5         '0.0%'              10
fit 100         '€0.00'             10
fit 123456789.5 ''                  12
fit 1234        '€#,##0.00'         15      'leftstring A0 = "ábcdef"'
fit 1234567     '€#,##0.00'         16      'pad 3 A0'
# so it can be seen
(cell 1234567 '€#,##0.00'; echo 'goto A0') > $F
assert 'keys $F "aa :e!\x20txt\x20$O\r :q!\r" > /dev/null; cat $O'  '€1,234,567.00      1.00'
check_vallog curses

### the screen. without the colors, and with a space where the cursor was moved
plain() {
    python3 -c 'import re, sys
t = sys.stdin.buffer.read().decode("utf8", "replace")
t = re.sub(r"\x1b\[[0-9;]*m|\x1b\(.|\x0f", "", t)
t = re.sub(r"\x1b\[([0-9]*)C", lambda m: " " * int(m.group(1) or 1), t)
t = re.sub(r"(.)\x1b\[([0-9]+)b", lambda m: m.group(1) * (int(m.group(2)) + 1), t) # a repeated character
print(sys.argv[1] in t)' "$1"
}
# $1 name of the file. $2 what has to be seen
shown() {
    FILE=$1; SHOWN=$2
    assert 'keys $FILE ":q!\r" | plain "$SHOWN"'           'True'
    check_vallog curses
}
for s in '$' '€' '¥' '🐑'; do
    (cell 5 "${s}0.00"; echo 'goto A0') > $F
    shown $F                                               "A0 (${s}0.00) [5]"
    [ "$s" == '🐑' ] && P='    ' || P='     '
    shown $F                                               "$P${s}5.00      1.00"
done
# a number next to a text that has several lines
for s in '$' '€' '¥'; do
    printf 'leftstring A0 = "ab\\ncd"\nlet A0 = 5\nfmt A0 "%s0.00"\nformat 0 2\ngoto B5\n' "$s" > $F
    shown $F                                               "cd   ${s}5.00"
done
# names with other letters
printf 'newsheet "año €"\nmovetosheet "año €"\nlet A0 = 5\ngoto A0\n' > ${NAME}_in_ñandú.sc
shown ${NAME}_in_ñandú.sc                                  "${NAME}_in_ñandú.sc:{año €}  A0 (10 2 0) [5]"

clean
assert_end ${NAME}
