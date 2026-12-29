#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# commands that are received late with a pipe, and build with libxlsxwriter but without the libraries used to import xlsx (issue 946)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test42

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

# keep just the output of the commands
clean() {
    grep -v '^$\|Interp\|Change: \|Writing file\|No such device'
}

# $1 shell commands that write what sc-im receives with a pipe. $2 expected output
test_pipe() {
    WRITE="$1"
    assert 'eval "$WRITE" | eval $VALGRIND_CMD ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1 | clean' "$2"
    check_vallog
}

# $1 redirection used as stdin. $2 expected output
test_stdin() {
    REDIR="$1"
    assert 'eval "$VALGRIND_CMD ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload $REDIR" 2>&1 | clean' "$2"
    check_vallog
}

# with the interface. $1 shell commands that write what sc-im receives with a pipe. the content of the sheet is printed.
# python is used just to have a terminal
interface() {
    rm -f ${NAME}_out.csv
    python3 -c 'import fcntl, os, pty, select, struct, subprocess, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm"
    os.environ["LC_ALL"] = "C.UTF-8"
    writer = subprocess.Popen(["bash", "-c", sys.argv[1]], stdout=subprocess.PIPE)
    os.dup2(writer.stdout.fileno(), 0)
    os.execvp(sys.argv[2], sys.argv[2:])
keys = [b"=7\n", b":e! csv test42_out.csv\n", b":q!\n"]
out, limit = b"", time.time() + 25
while time.time() < limit:
    if not select.select([fd], [], [], 0.3)[0]:
        if keys and b"NORMAL" in out: os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$1" $(eval echo $VALGRIND_CMD) ../src/sc-im ${NAME}.sc --nodebug
    [ -f ${NAME}_out.csv ] && cat ${NAME}_out.csv
    rm -f ${NAME}_out.csv
}

# $1 shell commands that write to the pipe. $2 expected content of the sheet
test_interface() {
    WRITE="$1"
    assert 'interface "$WRITE"' "$2"
    check_vallog curses
}

### commands that are not ready when the file was already loaded
test_pipe 'echo "GETNUM A0"'                                             '5'
test_pipe 'sleep 3; echo "GETNUM A0"'                                    '5'
test_pipe 'sleep 3; echo "LET A0=6"; sleep 1; echo "RECALC"; echo "GETNUM A0:B0"' '6\n12'
test_pipe 'echo "GETNUM A0"; sleep 3; echo "GETNUM B0"'                  '5\n10'
# no commands
test_pipe 'sleep 1'                                                      ''
test_stdin '< /dev/null'                                                 ''
test_stdin '<&-'                                                         ''
echo 'GETNUM A1' > ${NAME}_cmds
test_stdin '< ${NAME}_cmds'                                              '15'
# there is no need to wait for commands just to show the version or the help
for option in --version --help; do
    assert "sleep 4 | timeout 2 ../src/sc-im $option > /dev/null 2>&1; echo \${PIPESTATUS[1]}" '0'
done
### the same with the interface. the keyboard is used after that
test_interface 'echo "LET C1 = 3"'                                       '7.00,14.00,hello\n21.00,,3.00'
test_interface 'sleep 5; echo "LET C1 = 3"'                              '7.00,14.00,hello\n21.00,,3.00'
test_interface 'sleep 1'                                                 '7.00,14.00,hello\n21.00'

### issue 946: each library is optional. sc-im is built here hiding some of them from pkg-config
# $1 libraries that are hidden
build() {
    rm -rf ${NAME}_build
    mkdir -p ${NAME}_build/bin
    cp -r ../src ${NAME}_build/src
    cat > ${NAME}_build/bin/pkg-config <<EOF
#!/usr/bin/env bash
if [ "\$1" == "--exists" ]; then
    for lib in $1; do [[ " \$* " == *" \$lib "* ]] && exit 1; done
fi
exec $(command -v pkg-config) "\$@"
EOF
    chmod +x ${NAME}_build/bin/pkg-config
    PATH=$PWD/${NAME}_build/bin:$PATH make -C ${NAME}_build/src clean > /dev/null 2>&1
    PATH=$PWD/${NAME}_build/bin:$PATH make -C ${NAME}_build/src 2>&1 | grep 'error: '
    [ -x ${NAME}_build/src/sc-im ] && echo built
}

# $1 file to open. $2 command
built() {
    echo "$2" > ${NAME}_cmds
    ${NAME}_build/src/sc-im $1 --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | clean
}

if command -v pkg-config > /dev/null && pkg-config --exists xlsxwriter; then
    for lib in libxml-2.0 libzip 'libxml-2.0 libzip'; do
        assert "build '$lib'"                                            'built'
        assert "built ${NAME}.sc 'EXECUTE \"e! xlsx ${NAME}_out.xlsx\"'" "File \"${NAME}_out.xlsx\" written"
        assert "built ${NAME}_out.xlsx 'GETNUM A0'"                      'XLSX import support not compiled in'
        # what was exported is right
        if pkg-config --exists libxml-2.0 libzip; then
            echo 'GETNUM A0:B1' > ${NAME}_cmds
            assert '../src/sc-im ${NAME}_out.xlsx --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | clean' '5\n10\n15'
        fi
        rm -f ${NAME}_out.xlsx
    done
    assert "build 'xlsxwriter'"                                          'built'
    assert "built ${NAME}.sc 'EXECUTE \"e! xlsx ${NAME}_out.xlsx\"'"     'XLSX export support not compiled in'
else
    echo "libxlsxwriter not found. the build is not tested"
fi

rm -rf ${NAME}_build ${NAME}_out.xlsx ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
