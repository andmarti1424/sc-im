#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# references after inserting cells with sj and sl: they follow the cells, but a range that is wider than what is shifted is not modified

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test30

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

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

# print the sheets and cells of the file that was saved
cells() {
    [ -f ${NAME}_out.sc ] || return 0
    sed -n -e 's/{"Sheet1"}!//g' -e '/^\(movetosheet\|let\|leftstring\|rightstring\) /p' ${NAME}_out.sc
}

# $1 file $2 commands. Print the output, without the name of the first sheet in the formulas
output() {
    echo -e "$2" | eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload 2>&1 | grep -v '^$\|Interp\|Change: \|written' | sed 's/{"Sheet1"}!//g'
}

# $1 keys to send. python is used just to have a terminal
keys() {
    rm -f ${NAME}_out.sc
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm"
    os.execvp(sys.argv[2], sys.argv[2:])
out, sent, limit = b"", False, time.time() + 60
while time.time() < limit:
    if not select.select([fd], [], [], 0.2)[0]:
        # nothing else to show: it is waiting for keys
        if not sent and b"Sheet1" in out:
            os.write(fd, sys.argv[1].encode())
            sent = True
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$1" $(eval echo $VALGRIND_CMD) ../src/sc-im ${NAME}.sc --nodebug
    cells
}
# $1 commands. $2 expected output
test_output() {
    CMD="$1"
    assert 'output ${NAME}.sc "$CMD"' "$2"
    check_vallog
}

# $1 commands. $2 expected cells once saved
test_saved() {
    rm -f ${NAME}_out.sc
    CMD="$1\nEXECUTE \"w! ${NAME}_out.sc\""
    assert 'output ${NAME}.sc "$CMD" > /dev/null; cells' "$2"
    check_vallog
}

# $1 keys. $2 expected cells once saved
test_keys() {
    KEYS="$1"$':w! test30_out.sc\n:q!\n'
    assert 'keys "$KEYS"' "$2"
    check_vallog curses
}

# $1 command. $2 cell that is not moved by it. $3 formula. $4 formula after the command. $5 its value
# it is checked in the same sheet, and in other one
test_ref() {
    local later="$1\nGETEXP $2\nGETNUM $2"
    test_output "LET $2=$3\nRECALC\n$later" "$4\n$5"
    # in other sheet, with undo and redo. the value has to be the one of the saved formula
    local ori; ori="$(../src/sc-im ${NAME}.sc --nocurses --quit_afterload 2>&1 <<< "$(echo -e "LET $2=$3\nRECALC\nGETEXP $2\nGETNUM $2")" | grep -v '^$' | sed 's/{"Sheet1"}!//g')"
    local other; other="$(echo "$3" | sed 's/\(\$\?[A-D]\$\?[0-9]\+\)/{"Sheet1"}!\1/g')"
    local get='MOVETOSHEET "Sheet2"\nRECALC\nGETEXP A0\nGETNUM A0\nMOVETOSHEET "Sheet1"'
    test_output "MOVETOSHEET \"Sheet2\"\nLET A0=$other\nMOVETOSHEET \"Sheet1\"\n$1\n$get\nUNDO\n$get\nREDO\n$get" "$4\n$5\n$ori\n$4\n$5"
}

### shift cells down. A2 is moved to A3
J='SHIFT A2:A2 "j"'
test_ref "$J" Z0 'A2'                   'A3'                  3
test_ref "$J" Z0 '$A$2'                 '$A$3'                3
test_ref "$J" Z0 'A1'                   'A1'                  2
test_ref "$J" Z0 'B2'                   'B2'                  30
test_ref "$J" Z0 '@if(A0,A1,A2)'        '@if(A0,A1,A3)'       2
# ranges in the column that is shifted: they are extended or moved
test_ref "$J" Z0 '@sum(A0:A5)'          '@sum(A0:A6)'         21
test_ref "$J" Z0 '@sum(A2:A4)'          '@sum(A3:A5)'         12
test_ref "$J" Z0 '@sum(A4:A2)'          '@sum(A5:A3)'         12
test_ref "$J" Z0 '@sum(A0:A1)'          '@sum(A0:A1)'         3
test_ref "$J" Z0 '@rows(A0:A2)'         '@rows(A0:A3)'        4
# ranges that have other columns too: they remain where they are
test_ref "$J" Z0 '@sum(A2:B4)'          '@sum(A2:B4)'         127
test_ref "$J" Z0 '@sum(A0:B5)'          '@sum(A0:B5)'         225
test_ref "$J" Z0 '@sum(B4:A2)'          '@sum(B4:A2)'         127
test_ref "$J" Z0 '@sum(A2:C2)'          '@sum(A2:C2)'         330
test_ref "$J" Z0 '@sum($A$3:$B$3)'      '@sum($A$3:$B$3)'     43
test_ref "$J" Z0 '@rows(A0:B2)'         '@rows(A0:B2)'        3
test_ref "$J" Z0 '@sum(B0:C5)'          '@sum(B0:C5)'         2310
test_ref "$J" Z0 '@vlookup(A0:B5,2,1)'  '@vlookup(A0:B5,2,1)' 20
test_ref "$J" Z0 '@if(1,A2,@sum(A2:B4))' '@if(1,A3,@sum(A2:B4))' 3
test_ref "$J" Z0 '@sum(A2:B4)+@sum(A2:A4)' '@sum(A2:B4)+@sum(A3:A5)' 139
# more than a cell
test_ref 'SHIFT A2:B3 "j"' Z0 '@sum(A2:B4)' '@sum(A4:B6)'     132
test_ref 'SHIFT A2:B3 "j"' Z0 '@sum(A0:B2)' '@sum(A0:B4)'     66
test_ref 'SHIFT A2:B3 "j"' Z0 '@sum(A2:C4)' '@sum(A2:C4)'     1233
test_ref 'SHIFT A2:B3 "j"' Z0 '@sum(B2:C5)' '@sum(B2:C5)'     1870

### shift cells to the right. A2 is moved to B2
L='SHIFT A2:A2 "l"'
test_ref "$L" A20 'A2'                  'B2'                  3
test_ref "$L" A20 'B2'                  'C2'                  30
test_ref "$L" A20 'A3'                  'A3'                  4
# ranges in the row that is shifted
test_ref "$L" A20 '@sum(A2:B2)'         '@sum(B2:C2)'         33
test_ref 'SHIFT B2:B2 "l"' A20 '@sum(A2:C2)' '@sum(A2:D2)'    333
test_ref 'SHIFT B2:B2 "l"' A20 '@cols(A2:B2)' '@cols(A2:C2)'  3
# ranges that have other rows too
test_ref "$L" A20 '@sum(A2:A4)'         '@sum(A2:A4)'         9
test_ref "$L" A20 '@sum(A0:B5)'         '@sum(A0:B5)'         201
test_ref "$L" A20 '@sum(A1:A2)'         '@sum(A1:A2)'         2
test_ref "$L" A20 '@sum(B0:B5)'         '@sum(B0:B5)'         183
test_ref 'SHIFT A2:A3 "l"' A20 '@sum(A2:B3)' '@sum(B2:C3)'    77

### sj and then sk (or sl and sh) in the same cell: everything is as before
for i in 'A2' '@sum(A0:A5)' '@sum(A2:A4)' '@sum(A2:B4)' '@sum(A0:C5)'; do
    for j in 'j k Z0' 'l h A20'; do
        set -- $j
        test_output "LET $3=$i\nSHIFT A2:A2 \"$1\"\nSHIFT A2:A2 \"$2\"\nGETEXP $3" "$i"
    done
done

### with the keyboard, several times, and undo
FORM=$'gg0lllll=@sum(A2:B4)\nl=@sum(A2:A4)\nl=@sum(A1:B2)\nl=A4\n'
test_move() {
    KEYS="$FORM$1"
    assert 'keys "$KEYS"$'"'"':w! test30_out.sc\n:q!\n'"'"' | grep "^let [FGHI]0"' "$2"
    check_vallog curses
}
ORI='let F0 = @sum(A2:B4)\nlet G0 = @sum(A2:A4)\nlet H0 = @sum(A1:B2)\nlet I0 = A4'
AFTER='let F0 = @sum(A2:B4)\nlet G0 = @sum(A4:A6)\nlet H0 = @sum(A1:B2)\nlet I0 = A6'
test_move 'gg0jj2sj' "$AFTER"
test_move 'gg0jjsjsj' "$AFTER"
test_move 'gg0jj2sju' "$ORI"
test_move $'gg0jj2sju\x12' "$AFTER"
test_move $'gg0jjsjsjuu\x12\x12uu' "$ORI"
test_move 'gg0jjvlsj' 'let F0 = @sum(A3:B5)\nlet G0 = @sum(A3:A5)\nlet H0 = @sum(A1:B3)\nlet I0 = A5'
test_move 'gg0jjsl' 'let F0 = @sum(A2:B4)\nlet G0 = @sum(A2:A4)\nlet H0 = @sum(A1:B2)\nlet I0 = A4'

rm -f ${NAME}_out.sc
assert_end ${NAME}
