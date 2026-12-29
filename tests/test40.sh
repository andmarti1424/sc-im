#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# keys pressed while a file is being loaded, and errors of the formulas shown when loading (issue 998)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test40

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
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | grep -v '^$\|Interp\|Change: \|Writing file' | sed 's/{"ONE"}!//g'
    rm ${NAME}_cmds
}

# $1 file. $2 keys that are pressed before sc-im starts. $3 keys to send, separated by a space. each one is sent when nothing else is shown.
# $4 if set, commands that sc-im receives with a pipe. Print the content of ${NAME}_out.csv. python is used just to have a terminal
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
out, limit = b"", time.time() + 12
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

# $1 commands. $2 expected output
test_output() {
    CMD="$1"
    assert 'output ${NAME}.sc "$CMD"' "$2"
    check_vallog
}

# $1 keys. $2 expected content of the sheet. python escapes can be used, and \x20 for a space
test_keys() {
    KEYS="$1"' :e!\x20csv\x20test40_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "$KEYS"' "$2"
    check_vallog curses
}

# $1 content of a file. $2 commands. $3 expected output
test_file() {
    echo -e "$1" > ${NAME}_in.sc
    CMD="$2"
    assert 'output ${NAME}_in.sc "$CMD"' "$3"
    check_vallog
    rm ${NAME}_in.sc
}

# $1 content of a file. $2 commands. $3 expected output
test_file() {
    echo -e "$1" > ${NAME}_in.sc
    CMD="$2"
    assert 'output ${NAME}_in.sc "$CMD"' "$3"
    check_vallog
    rm ${NAME}_in.sc
}

# $1 file. $2 keys pressed before. $3 keys. $4 expected content of the sheet. $5 commands with a pipe
test_keys() {
    FILE=$1
    BEFORE="$2"
    KEYS="$3"' :e!\x20csv\x20test40_out.csv\n :q!\n'
    PIPE="$5"
    assert 'keys $FILE "$BEFORE" "$KEYS" "$PIPE"' "$4"
    check_vallog curses
}

### while loading, the cells that a formula needs might not have a value yet.
### just the errors that remain are shown, once the file is loaded, and with no need of pressing a key
ERR='Illegal numeric expression'
test_output 'GETNUM A0:A2\nGETEXP A0'                       "$ERR\n$ERR\nERROR\n10\nERROR\n@if(B0>0,2*B0,\"\")"
test_output 'LET B0=3\nRECALC\nGETNUM A0'                   "$ERR\n$ERR\n$ERR\n6"
test_file 'let A0 = @if(B0>0,7,"")\nlet B0 = 1'             'GETNUM A0'     '7'
test_file 'let A0 = @slen(@if(B0>0,"abc",5))\nlet B0 = 1'   'GETNUM A0'     '3'
test_file 'let A0 = @if(B0>0,7,@index(C0:D2,1))\nlet B0 = 1' 'GETNUM A0'    '7'
test_file 'let A0 = "a"+1\nlet B0 = 1'                      'GETNUM A0:B0'  "$ERR\nERROR\n1"
# the formulas that follow the one with the error were lost
test_file 'newsheet "ONE"\nmovetosheet "ONE"\nlet A0 = "a"+1\nlet A1 = 2*B1\nlet A2 = 2*3\nlet B1 = 5' 'GETNUM A0:A2\nGETEXP A1\nGETEXP A2' "$ERR\nERROR\n10\n6\n2*B1\n2*3"
# other errors
test_output 'LET F0=@if(D9>0,1,"")'                         "$ERR\n$ERR\n$ERR"
test_file 'let A0 = )\nlet B0 = 1'                          'GETNUM B0'     'syntax error: let A0 = )\n1'
test_file 'let A0 = A0+1\nlet B0 = 1'                       'GETNUM B0'     'Circular reference in eval (cell A0)\n1'

### the file is opened with no need of pressing keys
echo -e 'newsheet "ONE"\nlet C0 = 1\ngoto C0' > ${NAME}_ok.sc
test_keys ${NAME}.sc    ''      '=4\n'      '     ERROR,,4.00\n10.00,5.00\n     ERROR'
test_keys ${NAME}.sc    ''      'h =4\n'    '8.00,4.00,1.00\n10.00,5.00\n     ERROR'
### keys pressed while it is loaded are ignored. they were read as commands forever
for k in ' ' 'x' 'q' 'xxxxxxxx' ':q!' $'\n' $'let C0 = 9\n'; do
    test_keys ${NAME}_ok.sc "$k"    '=4\n'  ',,4.00'
    test_keys ${NAME}.sc    "$k"    '=4\n'  '     ERROR,,4.00\n10.00,5.00\n     ERROR'
done
### commands that are received with a pipe are still run, and the keyboard can be used after that
test_keys ${NAME}_ok.sc ''      'l =4\n'    '7.00,,1.00,4.00'   'LET A0 = 7\n'
test_keys ${NAME}_ok.sc 'x'     'l =4\n'    '7.00,,1.00,4.00'   'LET A0 = 7\n'
test_keys ${NAME}_ok.sc ''      'l =4\n'    '7.00,8.00,1.00,4.00' 'LET A0 = 7\nLET B0 = 8\n'

rm -f ${NAME}_in.sc ${NAME}_ok.sc ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
