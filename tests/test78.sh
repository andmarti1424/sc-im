#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# background of the help, also in terminals with 8 colors. Issue #942. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test78

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

export LC_ALL=C.UTF-8
# the configuration of this test
export XDG_CONFIG_HOME=${NAME}_conf
clean() { rm -rf ${NAME}_conf ${NAME}_in*; }
clean
mkdir -p $XDG_CONFIG_HOME/sc-im
RC=$XDG_CONFIG_HOME/sc-im/scimrc

if [ "$1" == "keep-vallog" ]; then KEEP=$1; fi

# ncurses itself has blocks "possibly lost"
check_vallog() {
    #we check valgrind log
    assert_iffound_notcond ${NAME}_vallog "definitely lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "indirectly lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "Uninitialised value was created by a heap allocation"
    assert_iffound_notcond ${NAME}_vallog "Conditional jump or move depends on uninitialised value"
    assert_iffound_notcond ${NAME}_vallog "Invalid read of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid write of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid free() / delete"
    if [ "$KEEP" != "keep-vallog" ];then
        rm ${NAME}_vallog
    fi
}

# open the help, and print the colors that are used as background there, both for texts and for blanks. d is the default one
# $1 terminal
backgrounds() {
    python3 -c 'import fcntl, os, pty, re, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
    os.environ["TERM"] = sys.argv[1]
    os.execvp(sys.argv[2], sys.argv[2:])
# the output of each step: the sheet, the help, and after leaving it
steps, keys, limit = [b""], [b":h\r", b"q", b":q!\r"], time.time() + 40
while time.time() < limit:
    if not select.select([fd], [], [], 0.7)[0]:
        if keys and b"NORMAL" in steps[0]:
            os.write(fd, keys.pop(0))
            steps.append(b"")
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    steps[-1] += data
else: os.kill(pid, 9)

bg, used = "d", [set(), set()]
for n in (0, 1):
    # sequences that set colors; the ones that erase; other sequences; and texts
    for sgr, erase, other, text in re.findall(r"\x1b\[([0-9;]*)m|(\x1b\[[0-9]*[JKX])|(\x1b(?:\[[?>0-9;]*[A-Za-z]|[()].|[=>78M])|[\x00-\x1f])|([^\x00-\x1f]+)", steps[n].decode("utf-8", "replace")):
        if erase or text: used[n].add(bg)
        if other or erase or text: continue
        for c in sgr.split(";"):
            if c in ("", "0", "49"): bg = "d"
            elif c in ("40", "41", "42", "43", "44", "45", "46", "47"): bg = c[1]
print("help" if b"Move the cursor" in steps[1] or b"arrow keys" in steps[1] else "no help", *sorted(used[1]))' "$1" $(eval echo $VALGRIND_CMD) ../src/sc-im ${NAME}_in.sc --nodebug
}

printf 'let A1 = 5\ngoto C3\n' > ${NAME}_in.sc
for T in xterm screen linux xterm-256color; do
    # the default background is the one of the terminal
    rm -f $RC
    assert "backgrounds $T"                                 'help d'
    check_vallog
    # and it can be changed. The names of the keys, and the bar of the top, have their own types
    for TYPE in DEFAULT NORMAL HELP_HIGHLIGHT NUMB INPUT MODE INFO_MSG CELL_ID CELL_FORMAT CELL_CONTENT; do
        echo "color \"type=$TYPE fg=WHITE bg=BLUE\""
    done > $RC
    assert "backgrounds $T"                                 'help 4'
    check_vallog
done

clean
assert_end ${NAME}
