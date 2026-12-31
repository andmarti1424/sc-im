#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# a sheet saved with external_functions enabled is opened with no warning, and gf with a file that is in the home directory. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test70

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# the configuration of this test, and the file that a program would create
export XDG_CONFIG_HOME=$PWD/${NAME}_conf
CONF=$XDG_CONFIG_HOME/sc-im
RUN=${NAME}_marker
clean() { rm -rf ${NAME}_conf ${NAME}_dir $RUN ${NAME}_in.sc ${NAME}_out.sc ${NAME}_out.csv ${NAME}_cmds; }
clean
mkdir -p $CONF/lua $CONF/module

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
        if keys and (b"NORMAL" in out or b"was ignored" in out): os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$2" "$3" "$4" $(eval echo $VALGRIND_CMD) ../src/sc-im "$1" --nodebug
    [ -f ${NAME}_out.csv ] && cat ${NAME}_out.csv
    rm -f ${NAME}_out.csv
}



# print if the program was run
ran() { if [ -e $RUN ]; then echo RUN; rm -f $RUN; else echo NOT RUN; fi; }

# $1 content of scimrc. $2 lines of the sheet. $3 commands sent with a pipe. $4 expected output
test_sheet() {
    echo -e "$1" > $CONF/scimrc
    echo -e "$2" > ${NAME}_in.sc
    CMD="$3"
    assert 'output ${NAME}_in.sc "$CMD"; ran' "$4"
    check_vallog
}

# $1 content of scimrc. $2 lines of the sheet. $3 keys. $4 expected content of the sheet, and if the program was run
test_keys() {
    echo -e "$1" > $CONF/scimrc
    echo -e "newsheet \"ONE\"\n$2" > ${NAME}_in.sc
    KEYS="$3"' gg :e!\x20csv\x20'${NAME}'_out.csv\n :q!\n'
    assert 'keys ${NAME}_in.sc "" "$KEYS" ""; ran' "$4"
    check_vallog curses
}

### external_functions is not saved in the sheet, since a sheet can not enable it
F="${NAME}_out.sc"
echo 'set external_functions' > $CONF/scimrc
echo -e 'newsheet "ONE"\nlet A0 = 5\nleftstring B0 = @ext("echo",A0)' > ${NAME}_in.sc
assert 'output ${NAME}_in.sc "EXECUTE \"w! $F\"" | grep written; grep -c external_functions $F'  "File \"$F\" written\n0"
check_vallog
# so there is no warning when it is opened, and it works in the same way
assert 'output $F "GETNUM A0\nGETSTRING B0"'                'Running external function...\n5\n5'
check_vallog
rm -f $F
# old versions saved it: there is no warning if it is already enabled
test_sheet 'set external_functions' 'set external_functions\nlet A0 = 5'    'GETNUM A0' '5\nNOT RUN'
test_sheet 'set external_functions' 'set noautocalc external_functions\nlet A0 = 5' 'GETNUM A0' '5\nNOT RUN'
# there is if not, and a sheet can not disable it either
OPT='can not be set in a sheet. Set it in scimrc'
test_sheet '' 'set external_functions\nlet A0 = 5'          'GETNUM A0'     "Line 1: external_functions $OPT\n5\nNOT RUN"
test_sheet 'set external_functions' 'set noexternal_functions\nleftstring A0 = @ext("echo",5)' 'GETSTRING A0' "Line 1: external_functions $OPT\nRunning external function...\n5\nNOT RUN"

### gf: ~/ at the beginning is the home directory, as in the shell. nothing else is expanded
echo '#!/bin/sh
echo "$#:$1" > '$PWD/${NAME}_gf > ${NAME}_open
chmod +x ${NAME}_open
echo "set default_open_file_under_cursor_cmd=\"$PWD/${NAME}_open\"" > $CONF/scimrc
# $1 text of the cell. $2 expected argument of the command
test_gf() {
    printf 'newsheet "ONE"\nleftstring A0 = "%s"\ngoto A0\n' "$1" > ${NAME}_in.sc
    KEYS='gf :q!\n'
    EXPECTED="$2"
    assert 'keys ${NAME}_in.sc "" "$KEYS" ""; ran; [ "$(cat ${NAME}_gf)" == "1:$EXPECTED" ] && echo SAME || cat ${NAME}_gf'  'NOT RUN\nSAME'
    check_vallog curses
    rm -f ${NAME}_gf
}
test_gf '~/docs/a.pdf'              "$HOME/docs/a.pdf"
test_gf '~/my docs/a.pdf'           "$HOME/my docs/a.pdf"
test_gf "~/x; touch $RUN"           "$HOME/x; touch $RUN"
test_gf "~/\$(touch $RUN)"          "$HOME/\$(touch $RUN)"
test_gf '/tmp/~/a'                  '/tmp/~/a'
test_gf 'http://a.b/~user/'         'http://a.b/~user/'
test_gf '~user/a'                   '~user/a'
test_gf '~'                         '~'
rm -f ${NAME}_open

clean
assert_end ${NAME}
