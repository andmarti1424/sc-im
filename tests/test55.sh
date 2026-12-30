#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# import and export of csv: double quotes, long texts, spaces, and texts that look like numbers (issue 822). (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test55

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


# $1 content of the csv file $2 commands $3 expected
test_import() {
    printf -- "$1" > ${NAME}_in.csv
    CMD="$2"
    assert "output ${NAME}_in.csv \"\$CMD\"" "$3"
    check_vallog
}
# import and export have to give the same file. $1 content $2 expected, if it is not the same
test_same() {
    printf -- "$1" > ${NAME}_in.csv
    assert "output ${NAME}_in.csv 'EXECUTE \"e! csv ${NAME}_out.csv\"'" 'File "'${NAME}'_out.csv" written'
    check_vallog
    assert "cat ${NAME}_out.csv" "${2-$1}"
    # and saved as .sc
    output ${NAME}_in.csv "EXECUTE \"w! ${NAME}_in.sc\"" > /dev/null
    assert "output ${NAME}_in.sc 'EXECUTE \"e! csv ${NAME}_out.csv\"' > /dev/null; cat ${NAME}_out.csv" "${2-$1}"
    check_vallog
    rm -f ${NAME}_out.csv ${NAME}_in.sc
}

### double quotes
test_import '"2228 County Road I""22",x\n'      'GETSTRING A0:B0'   '2228 County Road I\\"22\nx'
test_same   '"2228 County Road I""22",x\n'
test_same   'a,"7194 ""O"" St","""all"""\n'
test_same   '"""",""""""\nx,y\n'
test_same   '"a "", b ""c, d",e\n'
test_same   '"a"",""b",c\n'
# not quoted at the beginning, so they are part of the text
test_same   '5" pipe,3\x27 6",z\n'              '"5"" pipe","3\x27 6""",z\n'
# spaces before the quotes (issue 816)
test_same   'a, "b c", "d, e"\n'                'a,b c,"d, e"\n'
# the quotes are never closed
test_import '"abc,def\nx,y\n'                   'GETSTRING A0:A1\nGETSTRING B1'  'abc,def\nx\ny'
# backslashes
test_same   'c:\\dir\\file,"a\\""b",\\foo\n'
test_same   '"end\\",z\n'                       'end\\,z\n'
# empty fields
test_same   ',b,,d\n"",x\n'                     ',b,,d\n,x\n'
test_same   'a,,\nb,,c\n'                       'a\nb,,c\n'
# the last line has no end of line, or the file is from Windows
test_same   'a,"b ""c"""'                       'a,"b ""c"""\n'
test_same   'a,"b ""c"""\r\nd,e\r\n'            'a,"b ""c"""\nd,e\n'

### long texts
for n in 1000 1023 1024 5000 70000; do
    X=$(printf 'x%.0s' $(seq $n))
    test_same "a,$X,b\n\"q, $X\"\"\",c\n"
done

### spaces
test_same   ' D&M Distributing,b  ,  c d\n'
test_same   '" a, b",c\n'

### texts that look like numbers
test_import '-,.,+,--,e5,1e,1e+,1e5.2,1.2.3,-.,E\n' 'GETSTRING A0:K0' '-\n.\n+\n--\ne5\n1e\n1e+\n1e5.2\n1.2.3\n-.\nE'
test_same   '-,.,+,--,e5,1e,1e+,1e5.2,1.2.3,-.,E\n'
test_import '5,-5,+5,5.,.5,-.5,1.5e3,1E2,2e-1,"7"\n' 'GETNUM A0:J0'  '5\n-5\n5\n5\n0.5\n-0.5\n1500\n100\n0.2\n7'
test_import '#x,@sum(,=A1,$5\n'                 'GETSTRING A0:D0'    '#x\n@sum(\n=A1\n$5'

### other delimiters
printf 'a\t"b ""c"""\td e\n' > ${NAME}_in.tab
assert "output ${NAME}_in.tab 'EXECUTE \"e! tab ${NAME}_out.tab\"' > /dev/null; cat ${NAME}_out.tab" 'a\t"b ""c"""\td e'
check_vallog
printf 'a;"b;c";d,e\n' > ${NAME}_in.csv
assert "$VALGRIND_CMD ../src/sc-im ${NAME}_in.csv --txtdelim=';' --nocurses --nodebug --quit_afterload --export_csv < /dev/null 2> /dev/null | grep ';'" 'a,b;c,"d,e"'
check_vallog

### quotes entered in sc-im
CMD='LEFTSTRING A0="a\\"b"\nLEFTSTRING B0="\\-"\nEXECUTE "e! csv '${NAME}'_out.csv"'
assert "output ${NAME}.sc \"\$CMD\" > /dev/null; cat ${NAME}_out.csv" '"a""b",-'
check_vallog

### the file is opened without having to press any key
printf 'a,"b ""c"" d"\n-,"e ""f"\n' > ${NAME}_in.csv
KEYS=':e!\x20csv\x20'${NAME}'_out.csv\n :q!\n'
assert "keys ${NAME}_in.csv '' \"\$KEYS\" ''" 'a,"b ""c"" d"\n-,"e ""f"'
check_vallog curses

rm -f ${NAME}_in.* ${NAME}_out.* ${NAME}_cmds
assert_end ${NAME}
