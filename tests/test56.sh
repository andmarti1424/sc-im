#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# only stdout is used to draw the screen (issue 759), and it is drawn again after a plot, a command, an editor or an error of Lua. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test56

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# configuration of this test: Lua scripts
export XDG_CONFIG_HOME=${NAME}_conf # short, so the error is seen in the screen
mkdir -p $XDG_CONFIG_HOME/sc-im/lua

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


# $1 file for stderr, or - to use the terminal too. $2 keys to send, separated by a space. each one is sent when nothing else is shown.
# $3... a number of key, and a text: print if that text is shown after that key, and before the next one
screen() {
    python3 -c 'import fcntl, os, pty, re, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ.update(TERM="xterm", LC_ALL="C.UTF-8", PATH=os.getcwd() + "/'${NAME}'_build/bin:" + os.environ["PATH"], EDITOR="fakeeditor")
    if sys.argv[1] != "-": os.dup2(os.open(sys.argv[1], os.O_WRONLY | os.O_CREAT | os.O_TRUNC), 2)
    args = "'"$RUN"' ../src/sc-im --nodebug '${NAME}'.sc".replace("../src", os.environ.get("SRC", "../src")).split()
    os.execvp(args[0], args)
keys = [k.encode().decode("unicode_escape").encode("latin1") for k in sys.argv[2].split(" ")]
shown, limit = [b""], time.time() + 60
while time.time() < limit:
    if not select.select([fd], [], [], 0.5)[0]:
        if keys and any(b"NORMAL" in x for x in shown):
            os.write(fd, keys.pop(0))
            shown.append(b"")
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    shown[-1] += data
else:
    os.kill(pid, 9)
    print("timeout")
clean = [re.sub(rb"\x1b\[[^a-zA-Z@]*[a-zA-Z@]|\x1b[()].|\x1b.", b"", x).decode("utf8", "replace") for x in shown]
for n, text in zip(sys.argv[3::2], sys.argv[4::2]):
    print("yes" if int(n) < len(clean) and text in clean[int(n)] else "no")' "$@"
}

# $1 keys $2... what to look for in the screen. all of it has to be there, and nothing has to be written to stderr
test_screen() {
    KEYS="$1"
    shift
    local yes="yes"
    for ((i = 2; i < $#; i += 2)); do yes="$yes\nyes"; done
    ARGS=("$@")
    # stderr is the terminal
    assert 'screen - "$KEYS" "${ARGS[@]}"' "$yes"
    [ -z "$RUN" ] || check_vallog curses
    # stderr is a file
    assert 'screen ${NAME}_err "$KEYS" "${ARGS[@]}"; cat ${NAME}_err' "$yes"
    [ -z "$RUN" ] || check_vallog curses
    rm -f ${NAME}_err
}
RUN=$(eval echo $VALGRIND_CMD)

### issue 759: nothing is written to stderr
test_screen ':q!\n'                                 0 '100.00'
test_screen '=1/0\n \\"@nval(\n \x1b :q!\n'         0 '100.00'

### commands. when returning, the sheet is shown again
test_screen ':!\x20echo\x20HELLO\n \n :q!\n'        1 'HELLO' 2 '100.00'
test_screen ':!\x20echo\x20HELLO\n \n =7\n :w!\x20test56_out.sc\n :q!\n' 1 'HELLO' 2 '200.00' 3 '7.00'
assert "grep -c '^let A3 = 7$' ${NAME}_out.sc" '1'
rm -f ${NAME}_out.sc

### errors of Lua are shown in the screen
if grep -q '^-DXLUA$' <<< "$(../src/sc-im --version 2>&1)"; then
    echo 'error("something bad")' > $XDG_CONFIG_HOME/sc-im/lua/${NAME}.lua
    test_screen '\\"@lua("'${NAME}'.lua",0)\n k :q!\n'   1 'FATAL ERROR' 1 'something bad' 2 '100.00'
    rm -f $XDG_CONFIG_HOME/sc-im/lua/${NAME}.lua
fi

### plots. sc-im is built here with a gnuplot that just shows the data it gets, as it might not be installed
RUN=
rm -rf ${NAME}_build
mkdir -p ${NAME}_build/bin
cp -r ../src ${NAME}_build/src
cat > ${NAME}_build/bin/gnuplot <<'EOF'
#!/usr/bin/env bash
echo "PLOTTED $3"
cat "$(sed "s/.*'\(.*\)'.*/\1/" <<< "$2")"
EOF
printf '#!/bin/sh\necho EDITED $1\n' > ${NAME}_build/bin/fakeeditor
chmod +x ${NAME}_build/bin/*
PATH=$PWD/${NAME}_build/bin:$PATH make -C ${NAME}_build/src clean > /dev/null 2>&1
PATH=$PWD/${NAME}_build/bin:$PATH make -C ${NAME}_build/src > /dev/null 2>&1
export SRC=${NAME}_build/src
for type in line scatter bar pie; do
    cp ../src/plot_$type $XDG_CONFIG_HOME/sc-im
    test_screen 'gg v j l :plot\x20'$type'\n \n =8.5\n :q!\n'  5 "plot_$type" 5 '200.00,50.00' 6 '100.00' 6 '50.00' 7 '8.5'
done
test_screen ':plotedit\x20line\n :q!\n'             1 'EDITED' 1 'plot_line' 1 '100.00'
test_screen ':plot\x20other\n :q!\n'                1 'plot option not valid'
# one after the other
test_screen 'gg v j l :plot\x20line\n \n :!\x20echo\x20HELLO\n \n gg v j l :plot\x20line\n \n :q!\n' 5 'PLOTTED' 6 '100.00' 7 'HELLO' 8 '100.00' 13 'PLOTTED' 14 '100.00'
unset SRC
rm -rf ${NAME}_build

rm -f ${NAME}_cmds ${NAME}_vallog
rm -rf ${NAME}_conf
assert_end ${NAME}
