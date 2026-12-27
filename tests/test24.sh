#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# paste formulas (Pc) and values (Pv) over cells that already have a formula, a text or a number

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test24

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
    os.environ["TERM"] = "xterm"
    os.execvp(sys.argv[2], sys.argv[2:])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
out, sent, limit = b"", False, time.time() + 60
while time.time() < limit:
    if not select.select([fd], [], [], 0.1)[0]: continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
    if not sent and b"Sheet1" in out:
        os.write(fd, sys.argv[1].encode())
        sent = True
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
    KEYS="$1"$':w! test24_out.sc\n:q!\n'
    assert 'keys "$KEYS"' "$2"
    check_vallog curses
}

YAB='YANKAREA {"Sheet1"}!A1:A3 "a"\nGOTO B1\n'
PC="${YAB}PASTEYANKED {\"Sheet1\"} 0 \"c\""
PV="${YAB}PASTEYANKED {\"Sheet1\"} 0 \"v\""

### 9, A1+1 and "text" over B0+1, B1+1 and "old"
test_output "$PC\nGETNUM B1:B2\nGETSTRING B3\nGETNUM C0:C2\nGETEXP B1\nGETEXP B2" "9\n10\ntext\n60\n90\n100\nB1+1"
test_output "$PV\nGETNUM B1:B2\nGETSTRING B3\nGETNUM C0:C2\nGETEXP B1\nGETEXP B2" "9\n10\ntext\n60\n90\n100"

# everything that is saved, after paste, recalc, undo and redo
ORI='movetosheet "Sheet1"\nlet A0 = 1\nlet B0 = A0+5\nlet C0 = B0*10\nlet A1 = 9\nlet B1 = B0+1\nlet C1 = B1*10\nlet A2 = A1+1\nlet B2 = B1+1\nlet C2 = B2*10\nleftstring A3 = "text"\nleftstring B3 = "old"\nlet B4 = 7\nlet A6 = A1+2\nlet A7 = A6+1\nmovetosheet "Sheet2"\nlet A0 = 50\nlet A1 = {"Sheet2"}!A0+1\nleftstring A2 = "other"\nmovetosheet "Sheet1"'
ALLC='movetosheet "Sheet1"\nlet A0 = 1\nlet B0 = A0+5\nlet C0 = B0*10\nlet A1 = 9\nlet B1 = 9\nlet C1 = B1*10\nlet A2 = A1+1\nlet B2 = B1+1\nlet C2 = B2*10\nleftstring A3 = "text"\nleftstring B3 = "text"\nlet B4 = 7\nlet A6 = A1+2\nlet A7 = A6+1\nmovetosheet "Sheet2"\nlet A0 = 50\nlet A1 = {"Sheet2"}!A0+1\nleftstring A2 = "other"\nmovetosheet "Sheet1"'
ALLV='movetosheet "Sheet1"\nlet A0 = 1\nlet B0 = A0+5\nlet C0 = B0*10\nlet A1 = 9\nlet B1 = 9\nlet C1 = B1*10\nlet A2 = A1+1\nlet B2 = 10\nlet C2 = B2*10\nleftstring A3 = "text"\nleftstring B3 = "text"\nlet B4 = 7\nlet A6 = A1+2\nlet A7 = A6+1\nmovetosheet "Sheet2"\nlet A0 = 50\nlet A1 = {"Sheet2"}!A0+1\nleftstring A2 = "other"\nmovetosheet "Sheet1"'
test_saved 'RECALC' "$ORI"
for i in "$PC@$ALLC" "$PV@$ALLV"; do
    P="${i%%@*}"; RES="${i#*@}"
    test_saved "$P" "$RES"
    test_saved "$P\nRECALC" "$RES"
    test_saved "$P\nUNDO" "$ORI"
    test_saved "$P\nUNDO\nREDO" "$RES"
    test_saved "$P\nUNDO\nREDO\nUNDO\nREDO\nRECALC" "$RES"
done

### number over text, text over number, and formula over text
one() {
    echo "YANKAREA {\"Sheet1\"}!$1:$1 \"a\"\nGOTO $2\nPASTEYANKED {\"Sheet1\"} 0 \"$3\"\nEXECUTE \"w! ${NAME}_out.sc\""
}
# $1 from $2 to $3 type $4 expected lines of that cell in the file
test_one() {
    rm -f ${NAME}_out.sc
    CMD="$(one $1 $2 $3)"; TO=$2
    assert 'output ${NAME}.sc "$CMD" > /dev/null; cells | sed -n "/^movetosheet \"Sheet1/,/^movetosheet \"Sheet2/p" | grep " $TO ="' "$4"
    check_vallog
}
for t in c v; do
    test_one A1 B3 $t 'let B3 = 9'
    test_one A3 B4 $t 'leftstring B4 = "text"'
    test_one A3 B1 $t 'leftstring B1 = "text"'
    test_one A1 B1 $t 'let B1 = 9'
done
test_one A2 B3 c 'let B3 = B2+1'
test_one A2 B3 v 'let B3 = 10'

### what was yanked and the destination overlap
OVER='YANKAREA {"Sheet1"}!A6:A7 "a"\nGOTO A7\nPASTEYANKED {"Sheet1"} 0 "c"'
GET='GETNUM A6:A8\nGETEXP A6\nGETEXP A7\nGETEXP A8'
test_output "$OVER\n$GET" "11\n12\n13\nA1+2\nA2+2\nA7+1"
test_output "$OVER\nUNDO\n$GET" "11\n12\nA1+2\nA6+1"
test_output "$OVER\nUNDO\nREDO\n$GET" "11\n12\n13\nA1+2\nA2+2\nA7+1"

### from other sheet. What depends on the destination has to be updated
for t in a c; do
    test_output "YANKAREA {\"Sheet2\"}!A0:A0 \"a\"\nGOTO B0\nPASTEYANKED {\"Sheet1\"} 0 \"$t\"\nGETNUM B0:B2\nGETNUM C0:C2\nUNDO\nGETNUM B0:C0\nREDO\nGETNUM B0:B2" "50\n51\n52\n500\n510\n520\n6\n60\n50\n51\n52"
done
OTHER='YANKAREA {"Sheet2"}!A0:A2 "a"\nGOTO B1\nPASTEYANKED {"Sheet1"} 0 "v"'
GET='GETNUM B1:B2\nGETSTRING B3\nGETNUM C1:C2\nGETEXP B1\nGETEXP B2'
test_output "$OTHER\n$GET" "50\n51\nother\n500\n510"
test_output "$OTHER\nUNDO\n$GET" "7\n8\nold\n70\n80\nB0+1\nB1+1"
test_output "$OTHER\nUNDO\nREDO\n$GET" "50\n51\nother\n500\n510"

### with the keyboard
test_keys $'gg0jvjjygg0jlPc' "$ALLC"
test_keys $'gg0jvjjygg0jlPcu\x12' "$ALLC"
test_keys $'gg0jvjjygg0jlPv' "$ALLV"
test_keys $'gg0jvjjygg0jlPvu\x12' "$ALLV"

rm -f ${NAME}_out.sc
assert_end ${NAME}
