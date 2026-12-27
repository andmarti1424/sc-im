#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# references to cells of deleted rows and columns: they are replaced by @ref, and ranges are reduced

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test29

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
    KEYS="$1"$':w! test29_out.sc\n:q!\n'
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

### delete a row
R='DELETEROW 2'
test_ref "$R" Z0 'A2'                  '@ref'               REF
test_ref "$R" Z0 '$A$2'                '@ref'               REF
test_ref "$R" Z0 'A2+B1'               '@ref+B1'            REF
test_ref "$R" Z0 'B1*(A2-1)'           'B1*(@ref-1)'        REF
test_ref "$R" Z0 'A1'                  'A1'                 2
test_ref "$R" Z0 'A3'                  'A2'                 4
test_ref "$R" Z0 '$A$3+A$1'            '$A$2+A$1'           6
# what is not evaluated is modified too
test_ref "$R" Z0 '@if(A0,A1,A2)'       '@if(A0,A1,@ref)'    2
# ranges
test_ref "$R" Z0 '@sum(A0:A5)'         '@sum(A0:A4)'        18
test_ref "$R" Z0 '@sum(A2:A4)'         '@sum(A2:A3)'        9
test_ref "$R" Z0 '@sum(A0:A2)'         '@sum(A0:A1)'        3
test_ref "$R" Z0 '@sum(A4:A2)'         '@sum(A3:A2)'        9
test_ref "$R" Z0 '@sum(A3:A4)'         '@sum(A2:A3)'        9
test_ref "$R" Z0 '@sum(A0:A1)'         '@sum(A0:A1)'        3
test_ref "$R" Z0 '@sum($A$0:$A$2)'     '@sum($A$0:$A$1)'    3
test_ref "$R" Z0 '@max(A0:C2)'         '@max(A0:C1)'        200
test_ref "$R" Z0 '@vlookup(A0:B5,4,1)' '@vlookup(A0:B4,4,1)' 40
test_ref "$R" Z0 '@rows(A2:A4)'        '@rows(A2:A3)'       2
# the entire range
test_ref "$R" Z0 '@sum(A2:A2)'         '@ref'               REF
test_ref "$R" Z0 '@sum(A2:C2)'         '@ref'               REF
test_ref "$R" Z0 '@rows(A2:C2)'        '@ref'               REF
test_ref "$R" Z0 '@sum(A2:C2)+A0'      '@ref+A0'            REF
test_ref "$R" Z0 '@sum(A0:A2)+A2'      '@sum(A0:A1)+@ref'   REF
# first and last rows
test_ref 'DELETEROW 5' Z0 'A5'         '@ref'               REF
test_ref 'DELETEROW 5' Z0 '@sum(A0:A5)' '@sum(A0:A4)'       15

### delete a column
C='DELETECOL B'
test_ref "$C" A20 'B1'                 '@ref'               REF
test_ref "$C" A20 '$B$1+A0'            '@ref+A0'            REF
test_ref "$C" A20 'A1'                 'A1'                 2
test_ref "$C" A20 'C1'                 'B1'                 200
test_ref "$C" A20 '@sum(A0:C0)'        '@sum(A0:B0)'        101
test_ref "$C" A20 '@sum(B0:C0)'        '@sum(B0:B0)'        100
test_ref "$C" A20 '@sum(A0:B0)'        '@sum(A0:A0)'        1
test_ref "$C" A20 '@sum(A0:B2)'        '@sum(A0:A2)'        6
test_ref "$C" A20 '@sum(B0:B3)'        '@ref'               REF
test_ref "$C" A20 '@cols(A0:C0)'       '@cols(A0:B0)'       2

### shift cells up. Only the cells of those columns are deleted
K='SHIFT A2:A2 "k"'
test_ref "$K" Z0 'A2'                  '@ref'               REF
test_ref "$K" Z0 'A3'                  'A2'                 4
test_ref "$K" Z0 'B2'                  'B2'                 30
test_ref "$K" Z0 '@sum(A0:A5)'         '@sum(A0:A4)'        18
test_ref "$K" Z0 '@sum(A2:A3)'         '@sum(A2:A2)'        4
test_ref "$K" Z0 '@sum(A2:A2)'         '@ref'               REF
test_ref 'SHIFT A2:B3 "k"' Z0 '@sum(A2:B3)' '@ref'          REF
test_ref 'SHIFT A2:B3 "k"' Z0 '@sum(A0:B5)' '@sum(A0:B3)'   154
# ranges that are wider than what is shifted remain where they are
test_ref "$K" Z0 '@sum(A0:B5)'         '@sum(A0:B5)'        228
test_ref "$K" Z0 '@sum(A2:B4)'         '@sum(A2:B4)'        135
test_ref "$K" Z0 '@sum(A3:B4)'         '@sum(A3:B4)'        101
test_ref "$K" Z0 '@sum(A2:C2)'         '@sum(A2:C2)'        334

### shift cells to the left
S='SHIFT B2:B2 "h"'
test_ref "$S" A20 'B2'                 '@ref'               REF
test_ref "$S" A20 'C2'                 'B2'                 300
test_ref "$S" A20 '@sum(A2:C2)'        '@sum(A2:B2)'        303
test_ref "$S" A20 '@sum(A2:B2)'        '@sum(A2:A2)'        3
test_ref "$S" A20 '@sum(B2:B2)'        '@ref'               REF
test_ref "$S" A20 '@sum(B1:C2)'        '@sum(B1:C2)'        520

### what depends on a cell with @ref has the same error, also through a range, until the formula is replaced
DEP='LET Z0=A2\nLET Z1=Z0+1\nLET Y0=@sum(Z0:Z1)\nLET Y1=Y0/2\nRECALC'
test_output "$DEP\n$R\nRECALC\nGETNUM Z0\nGETNUM Z1\nGETNUM Y0:Y1" "REF\nREF\nREF\nREF"
test_output "$DEP\n$R\nUNDO\nGETNUM Z0\nGETNUM Z1\nGETNUM Y0:Y1" "3\n4\n7\n3.5"
test_output "$DEP\n$R\nLET Z0=A0\nRECALC\nGETNUM Z0\nGETNUM Z1\nGETNUM Y0:Y1" "1\n2\n3\n1.5"
# a text
test_output "LEFTSTRING Z0=D2#\"x\"\nLEFTSTRING Z1=D3#\"x\"\nLEFTSTRING Y1=Z1#D1\n$R\nRECALC\nGETEXP Z0\nGETEXP Z1\nGETSTRING Z1\nGETSTRING Y1" "@ref#\"x\"\nD2#\"x\"\nt3x\nt3xt1"

### save and load
rm -f ${NAME}_out.sc
CMD="LET Z0=A2+1\nLET Z1=@sum(A0:A2)\n$R\nEXECUTE \"w! ${NAME}_out.sc\""
assert 'output ${NAME}.sc "$CMD" > /dev/null; cells | grep "let Z"' 'let Z0 = @ref+1\nlet Z1 = @sum(A0:A1)'
check_vallog
assert 'output ${NAME}_out.sc "RECALC\nGETNUM Z0:Z1"' "REF\n3"
check_vallog

### several rows and columns, with the keyboard. $1 keys. $2 lines expected
FORM=$'gg0lllll=A2\nl=@sum(A1:A4)\nl=@sum(A2:A3)\nl=A4\n'
test_move() {
    KEYS="$FORM$1"
    assert 'keys "$KEYS"$'"'"':w! test29_out.sc\n:q!\n'"'"' | grep "^let [FGHI]0"' "$2"
    check_vallog curses
}
ORI='let F0 = A2\nlet G0 = @sum(A1:A4)\nlet H0 = @sum(A2:A3)\nlet I0 = A4'
test_move '' "$ORI"
test_move 'gg0jj2dr' 'let F0 = @ref\nlet G0 = @sum(A1:A2)\nlet H0 = @ref\nlet I0 = A2'
test_move 'gg0jj2dru' "$ORI"
test_move $'gg0jj2dru\x12' 'let F0 = @ref\nlet G0 = @sum(A1:A2)\nlet H0 = @ref\nlet I0 = A2'
test_move 'gg0jjdrdr' 'let F0 = @ref\nlet G0 = @sum(A1:A2)\nlet H0 = @ref\nlet I0 = A2'
test_move 'gg0jjdrdruu' "$ORI"
test_move 'gg0jjvjsk' 'let F0 = @ref\nlet G0 = @sum(A1:A2)\nlet H0 = @ref\nlet I0 = A2'
# x and dd just remove the content of the cell (issue 538)
test_move 'gg0jjx' "$ORI"
test_move 'gg0jjdd' "$ORI"
test_move 'gg0jjvjx' "$ORI"
# insert rows after deleting: the references that remain are still valid
test_move 'gg0jjdrir' 'let F0 = @ref\nlet G0 = @sum(A1:A4)\nlet H0 = @sum(A3:A3)\nlet I0 = A4'

rm -f ${NAME}_out.sc
assert_end ${NAME}
