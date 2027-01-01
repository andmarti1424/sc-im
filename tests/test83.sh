#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# the interface cannot be enabled or disabled when sc-im is already running. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test83

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

export LC_ALL=C.UTF-8
FEATURES=$(../src/sc-im --version 2>&1)

# the configuration of this test
export XDG_CONFIG_HOME=${NAME}_conf
clean() { rm -rf ${NAME}_conf ${NAME}_in* ${NAME}_out*; }
clean
mkdir -p $XDG_CONFIG_HOME/sc-im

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
# $1 file. $2 commands. Without the interface
run() {
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload <<< "$(echo -e "$2")" 2>&1 | grep -v '^$\|Interp\|Writing file\|^Change: \|^Config variable\|^loading line' || true
}

# $1 file. $2 keys, separated by a space. With the interface, in a terminal that can change its colors
keys() {
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm-256color"
    os.environ["LC_ALL"] = "C.UTF-8"
    os.execvp(sys.argv[2], sys.argv[2:])
keys = [k.encode().decode("unicode_escape").encode("latin1") for k in sys.argv[1].split(" ")]
out, limit = b"", time.time() + 40
while time.time() < limit:
    if not select.select([fd], [], [], 0.5)[0]:
        if keys and (b"NORMAL" in out or b"Warning" in out): os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)
sys.stdout.buffer.write(out)' "$2" $(eval echo $VALGRIND_CMD) ../src/sc-im "$1" --nodebug
}



F=${NAME}_in.sc
O=${NAME}_out.sc
echo 'let A0 = 7' > $F

### with the interface. sc-im goes on as if nothing was sent: the next commands work
for c in 'set\x20nocurses' 'set\x20nocurses=1' 'set\x20nocurses=0' 'set\x20curses'; do
    rm -f $O
    K=":$c\r :int\x20let\x20A1=8\r :w!\x20$O\r :q!\r"
    assert 'keys $F "$K" > /dev/null; grep "^let" $O'      'let A0 = 7\nlet A1 = 8'
    check_vallog curses
done
# also if it is in a file that is loaded
echo -e 'set nocurses=1\nlet A0 = 9' > ${NAME}_in2.sc
rm -f $O
assert 'keys $F ":load!\x20${NAME}_in2.sc\r :int\x20let\x20A1=8\r :w!\x20$O\r :q!\r" > /dev/null; grep "^let" $O'  'let A0 = 9\nlet A1 = 8'
check_vallog curses

# or in the configuration file
echo 'set nocurses=1' > $XDG_CONFIG_HOME/sc-im/scimrc
rm -f $O
assert 'keys $F ":int\x20let\x20A1=8\r :w!\x20$O\r :q!\r" > /dev/null; grep "^let" $O'  'let A0 = 7\nlet A1 = 8'
check_vallog curses
rm -f $XDG_CONFIG_HOME/sc-im/scimrc

### without the interface
for c in 'set curses' 'set nocurses=0' 'set nocurses=1' 'set nocurses'; do
    # it is not the name of a variable
    [ "$c" == 'set curses' ] && INVALID="Invalid config variable: 'curses'\n" || INVALID=""
    assert 'run $F "EXECUTE \"$c\"\nGETNUM A0\nLET A0=3\nGETNUM A0"'  "${INVALID}7\n3"
    check_vallog
    # the commands are read when the file was loaded, and not before it
    assert 'echo -e "$c\nGETNUM A0\nLET A0=3\nGETNUM A0\nQUIT" | ../src/sc-im $F --nocurses 2>&1 | grep "^[0-9]"'  '7\n3'
done

clean
assert_end ${NAME}
