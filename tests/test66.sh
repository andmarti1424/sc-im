#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# with autocalc, the commands LET, LEFTSTRING, etc. of a script update the value of the cell and of the ones that need it, as Excel does.
# functions that use a cell with an error show the same error. strtonum, and copy to the clipboard with tabs. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test66

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# configuration of this test: options
export XDG_CONFIG_HOME=$PWD/${NAME}_conf
mkdir -p $XDG_CONFIG_HOME/sc-im
echo 'set default_copy_to_clipboard_cmd="cat <"' > $XDG_CONFIG_HOME/sc-im/scimrc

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
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | grep -v '^$\|Interp\|Change: \|Writing file' | sed 's/{"ONE"}!//g; s/{"Sheet1"}!//g'
    rm ${NAME}_cmds
}

# $1 file. $2 keys sent before sc-im starts. $3 keys to send, separated by a space. Print the content of ${NAME}_out.csv
keys() {
    rm -f ${NAME}_out.csv
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm"
    os.environ["LC_ALL"] = "C.UTF-8"
    time.sleep(0.5)
    if sys.argv[3]:
        r, w = os.pipe()
        os.write(w, sys.argv[3].encode().decode("unicode_escape").encode())
        os.close(w)
        os.dup2(r, 0)
    os.execvp(sys.argv[4], sys.argv[4:])
os.write(fd, sys.argv[1].encode())
keys = [k.encode().decode("unicode_escape").encode("latin1") for k in sys.argv[2].split(" ")]
out, limit = b"", time.time() + 40
while time.time() < limit:
    if not select.select([fd], [], [], 0.3)[0]:
        if keys and b"NORMAL" in out: os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$2" "$3" "$4" $(eval echo $VALGRIND_CMD) ../src/sc-im $1 --nodebug
    [ -f ${NAME}_out.csv ] && cat ${NAME}_out.csv
    rm -f ${NAME}_out.csv
}


test_output() {
    CMD="$1"
    assert 'output ${NAME}.sc "$CMD"' "$2"
    check_vallog
}
### the value is there without RECALC
test_output 'LET B0=A0+1\nGETNUM B0'                        '4'
test_output 'LET B0=A0+1\nLET B1=B0+1\nGETNUM B0:B1'        '4\n5'
test_output 'LET B1=B0+1\nLET B0=A0+1\nGETNUM B0:B1'        '4\n5'
test_output 'LEFTSTRING B0=@upper("a")#"b"\nGETSTRING B0'   'Ab'
test_output 'RIGHTSTRING B0=E0#"x"\nGETSTRING B0'           'v3x'
test_output 'LABEL B0=E0#"x"\nGETSTRING B0'                 'v3x'
# the cells that need it: C0 is A0*2, D0 is C0+1, and E0 is a text with A0
test_output 'LET A0=5\nGETNUM C0:D0\nGETSTRING E0'          '10\n11\nv5'
test_output 'LET A0=A1+1\nGETNUM A0:D0'                     '5\n10\n11'
test_output 'LET A0=\nGETNUM C0:D0\nGETSTRING E0'           '0\n1\nv0'
test_output 'LET A0=5\nMOVETOSHEET "Two"\nGETNUM A0'        '500'
test_output 'LEFTSTRING B0="abcd"\nLET B1=@slen(B0)\nLEFTSTRING B0="ab"\nGETNUM B1'  '2'
test_output 'LET A0=5\nUNDO\nGETNUM A0:D0\nREDO\nGETNUM A0:D0'  '3\n6\n7\n5\n10\n11'
test_output 'LET B0=A0+1\nUNDO\nGETNUM B0\nREDO\nGETNUM B0' '4'
# with RECALC it is the same
test_output 'LET A0=5\nRECALC\nGETNUM C0:D0'                '10\n11'
# the error of a formula is shown just once
test_output 'LET B0=@year(10^20)\nGETNUM B0'                '@year: date out of range\nERROR'
# without autocalc, the values change with RECALC
test_output 'SET noautocalc\nLET B0=A0+1\nGETNUM B0\nRECALC\nGETNUM B0'  '0\n4'
test_output 'SET noautocalc\nLET A0=5\nGETNUM C0:D0\nRECALC\nGETNUM C0:D0'  '6\n7\n10\n11'
# the commands can be in a file that is loaded with the script
test_output 'LET A0=5\nEXECUTE "e! csv '${NAME}'_out.csv"'  "File \"${NAME}_out.csv\" written"
assert "head -1 ${NAME}_out.csv" '5.00,,10.00,11.00,v5,,ERROR'
rm -f ${NAME}_out.csv

### errors: G0 is 1/0
for f in 'G0+1' 'G0/2' '2/G0' '@sum(G0:G1)' '@avg(G0:G1)' '@max(G0:G1)' '@min(G0:G1)' '@prod(G0:G1)' '@index(G0:G1,1)' '@nval("G",0)' '@nval("G",0)+1' '@sum(G0:G1)*2'; do
    echo -e "let G0 = 1/0\nlet G1 = 2\nlet H0 = $f\nlet I0 = H0+1\nlet H1 = 7" > ${NAME}_in.sc
    assert "output ${NAME}_in.sc 'GETNUM H0:I1'"            'ERROR\nERROR\n7'
    check_vallog
done
echo -e 'let G0 = 1/0\nlet H0 = @nval("G",0)\nlet I0 = 7\nleftstring J0 = @sval("G",0)' > ${NAME}_in.sc
assert "output ${NAME}_in.sc 'EXECUTE \"e! csv ${NAME}_out.csv\"' > /dev/null; cat ${NAME}_out.csv" ',,,,,,ERROR,ERROR,7.00,ERROR'
rm -f ${NAME}_in.sc ${NAME}_out.csv

### strtonum. only the texts that are a number change. the text does not remain in the cell
F="${NAME}_out.sc"
CMD='strtonum A5:A10\nEXECUTE "w! '$F'"'
assert 'output ${NAME}.sc "$CMD"; sed -n "s/^\([a-z]* A\([5-9]\|10\) = .*\)/\1/p" $F' "File \"$F\" written\nlet A5 = 12\nleftstring A6 = \"abc\"\nlet A7 = 1000\nlet A8 = -150\nleftstring A9 = \"12 apples\"\nleftstring A10 = \"D0\""
check_vallog
test_output 'strtonum A5:A10\nGETNUM A5:A10'                '12\n1000\n-150'
test_output 'strtonum A5:A10\nGETSTRING A5:A10'             'abc\n12 apples\nD0'
# the texts return with just one undo
test_output 'strtonum A5:A10\nUNDO\nGETSTRING A5:A10\nREDO\nGETNUM A5:A10'  '12\nabc\n 1 000 \n-1.5e2\n12 apples\nD0\n12\n1000\n-150'
test_output 'strtonum A5:A5\nUNDO\nGETSTRING A5\nGETNUM B5' '12\n2'
# the cells that need it are updated
test_output 'LET B6=A5+1\nstrtonum A5:A5\nGETNUM B6'        '13'
rm -f $F

### copy to the clipboard with tabs: there is a tab between the cells, and not after the last one
echo -e 'set copy_to_clipboard_delimited_tab=1\nlet A0 = 1\nleftstring B0 = "x"\nlet C1 = 3' > ${NAME}_in.sc
assert "output ${NAME}_in.sc 'CCOPY A0:C1'"                 '1.00\tx\t\n\t\t3.00Content copied to clipboard'
assert "output ${NAME}_in.sc 'CCOPY A0:B0'"                 '1.00\txContent copied to clipboard'
assert "output ${NAME}_in.sc 'CCOPY C0:C1'"                 '3.00Content copied to clipboard'
check_vallog
rm -f ${NAME}_in.sc

rm -rf ${NAME}_conf
assert_end ${NAME}
