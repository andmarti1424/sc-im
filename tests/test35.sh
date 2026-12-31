#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# @fmt, @chr, @replace and @sval: results, invalid arguments, and changes in the cells used in any of the arguments

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test35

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

# $1 file $2 commands. Print the output, without the name of the sheet ONE in the formulas
output() {
    echo -e "$2" > ${NAME}_cmds
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | grep -v '^$\|Interp\|Change: ' | sed 's/{"ONE"}!//g'
    rm ${NAME}_cmds
}

# $1 file. $2 keys to send. Print the cell F1 as it is seen, at the end. python is used just to have a terminal
keys() {
    rm -f ${NAME}_out.csv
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
        if not sent and b"ONE" in out:
            os.write(fd, sys.argv[1].encode())
            sent = True
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$2" $(eval echo $VALGRIND_CMD) ../src/sc-im $1 --nodebug
    [ -f ${NAME}_out.csv ] && sed -n 2p ${NAME}_out.csv | cut -d, -f6
    rm -f ${NAME}_out.csv
}

# $1 commands. $2 expected output
test_output() {
    CMD="$1"
    assert 'output ${NAME}.sc "$CMD"' "$2"
    check_vallog
}

# the file ${NAME}.sc, adding $1 (cells) before the content of the sheets. so the formulas are loaded before the cells they need
file_before() {
    { sed -n '1p' ${NAME}.sc; echo 'movetosheet "ONE"'; echo -e "$1"; sed -n '2,$p' ${NAME}.sc; echo "goto ${2:-A0}"; } > ${NAME}_in.sc
}

# $1 cells to load. $2 commands. $3 expected output
test_load() {
    file_before "$1"
    CMD="$2"
    assert 'output ${NAME}_in.sc "$CMD"' "$3"
    check_vallog
    rm ${NAME}_in.sc
}

# $1 cells to load. $2 cell where the cursor is. $3 keys. $4 expected content of F1. No recalc is done
test_keys() {
    file_before "$1" $2
    KEYS="$3"$':int movetosheet "ONE"\n:e! csv test35_out.csv\n:q!\n'
    assert 'keys ${NAME}_in.sc "$KEYS"' "$4"
    check_vallog curses
    rm ${NAME}_in.sc
}


### results
test_output 'LEFTSTRING F1=@fmt("%.1f",H2)\nLEFTSTRING F2=@fmt("**%6.3f** 100%%",10.5)\nLEFTSTRING F3=@fmt("%-+8.2E|",H2)\nLEFTSTRING F4=@fmt("%lg",H2)\nLEFTSTRING F5=@fmt("text",H2)\nRECALC\nGETSTRING F1:F5' '5.0\n**10.500** 100%\n+5.00E+00|\n5\ntext'
test_output 'LEFTSTRING F1=@chr(65)\nLEFTSTRING F2=@chr(H2+61)\nLEFTSTRING F3=@chr(16706)\nLEFTSTRING F4=@chr(0)#"x"\nLET F5=@ascii(F3)\nRECALC\nGETSTRING F1:F4\nGETNUM F5' 'A\nB\nAB\nx\n16706'
test_output 'LEFTSTRING F1=@replace(C3,"abc","Z")\nLEFTSTRING F2=@replace(C3,H3,H5)\nLEFTSTRING F3=@replace(C3,"x","Z")\nLEFTSTRING F4=@replace(C3,"abc","")\nRECALC\nGETSTRING F1:F4' 'Zdef\nCdef\nabcdef\ndef'
test_output 'LEFTSTRING F1=@sval("C",3)\nLEFTSTRING F2=@sval(H5,H1+1)\nRECALC\nGETSTRING F1:F2' 'abcdef\ntwo'

### arguments that are not valid. if the text to replace is empty nothing is replaced, as SUBSTITUTE does in Excel.
# @replace of an empty cell and @fmt with other conversions were a segfault
test_output 'LEFTSTRING F1=@replace(C3,D9,"Z")#"x"\nLEFTSTRING F2=@replace(D9,"a","Z")#"x"\nLEFTSTRING F3=@replace(D9,D9,D9)#"x"\nLEFTSTRING F4=@replace(C3,"","Z")#"x"\nRECALC\nGETSTRING F1:F4' 'abcdefx\nx\nx\nabcdefx'
for f in '%s' '%d' '%n' '%f %f' '%*f' '%.*f' '%Lf' '50%' '%.2'; do
    test_output "LEFTSTRING F1=@fmt(\"$f\",H2)\nGETEXP F1" "Invalid format in @fmt\n@fmt(\"$f\",H2)"
done
test_output 'LEFTSTRING F1=@fmt(D9,H2)#"x"\nRECALC\nGETSTRING F1' 'x'
test_output 'LEFTSTRING F1=@sval("ZZZ",1)#"x"\nLEFTSTRING F2=@sval("C",0-1)#"x"\nLEFTSTRING F3=@sval("D",9)#"x"\nRECALC\nGETSTRING F1:F3' 'x\nx\nx'
test_output 'LEFTSTRING F1=@sval("F",1)\nGETEXP F1' "Circular reference in seval (cell F1)\n@sval(\"F\",1)"

### the formulas are loaded before the cells they need
test_load 'leftstring F1 = @fmt(H4,H2)\nleftstring F2 = @chr(H2+60)\nleftstring F3 = @replace(C3,H3,H5)\nleftstring F4 = @sval(H5,H1)' 'GETSTRING F1:F4' '5.00\nA\nCdef\none'
test_output 'LEFTSTRING F1=@fmt("%g",H9)\nLET H9=3\nRECALC\nGETSTRING F1\nUNDO\nRECALC\nGETSTRING F1\nREDO\nRECALC\nGETSTRING F1' '3\n0\n3'

### without a recalc, with the keyboard
test_keys 'leftstring F1 = @fmt("%.2f",H1)'         H1 $'=2\n' '2.00'
test_keys 'leftstring F1 = @fmt(H4,H1)'             H4 $'\\%.1f\n' '1.0'
test_keys 'leftstring F1 = @fmt("%.2f",H1)'         H1 $'=2\nu' '1.00'
test_keys 'leftstring F1 = @chr(H2+60)'             H2 $'=6\n' 'B'
test_keys 'leftstring F1 = @replace(C3,"abc","Z")'  C3 $'\\abcabc\n' 'ZZ'
test_keys 'leftstring F1 = @replace(C3,H3,"Z")'     H3 $'\\def\n' 'abcZ'
test_keys 'leftstring F1 = @replace(C3,H3,"Z")'     H3 $'x' 'abcdef'
test_keys 'leftstring F1 = @replace(C3,"abc",H3)'   H3 $'\\def\n' 'defdef'
test_keys 'leftstring F1 = @sval("C",H1+1)'         H1 $'=2\n' 'abcdef'
test_keys 'leftstring F1 = @sval(H5,3)'             H5 $'\\H\n' 'abc'
# the cell that is read by @sval
test_keys 'leftstring F1 = @sval("C",3)'            C3 $'\\new\n' 'new'
test_keys 'leftstring F1 = @sval("D",9)'            D9 $'\\new\n' 'new'
test_keys 'leftstring F1 = @sval("C",H1)'           H1 $'=2\n:int goto C2\n\\new\n' 'new'

rm -f ${NAME}_in.sc ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
