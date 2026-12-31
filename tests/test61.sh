#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# modes of the terminal while sc-im uses it, when it is paused, and when it ends. Ctrl-y must not suspend it (issue 768). (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test61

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

# print the modes of the terminal (icanon, isig, iexten. "-" if they are off) in each stage:
# start: sc-im waits for a key. external: while a command runs. back: after the command. stopped: after Ctrl-z.
# fg: when it continues. end: if all the modes are the same ones than before sc-im. $1 if set, commands that sc-im receives with a pipe
# $2 "valgrind", or "stop" to press Ctrl-z: valgrind can not run it, as it ignores the stop of a program
modes() {
    RUN=""; [ "$2" == "valgrind" ] && RUN=$(eval echo $VALGRIND_CMD)
    python3 -c 'import fcntl, os, pty, select, signal, struct, sys, termios, time
if os.fork(): sys.exit(os.waitstatus_to_exitcode(os.wait()[1]))
os.setsid()
fd, tty = pty.openpty()
fcntl.ioctl(tty, termios.TIOCSCTTY, 0)
fcntl.ioctl(tty, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
signal.signal(signal.SIGTTOU, signal.SIG_IGN)
os.environ["TERM"], os.environ["LC_ALL"] = "xterm", "C.UTF-8"
initial = termios.tcgetattr(tty)
def show(stage):
    flags = termios.tcgetattr(tty)[3]
    print(stage, *[("" if flags & getattr(termios, f.upper()) else "-") + f for f in ("icanon", "isig", "iexten")])
pid = os.fork()
if pid == 0:
    os.setpgid(0, 0)
    os.tcsetpgrp(tty, os.getpid())
    signal.signal(signal.SIGTTOU, signal.SIG_DFL)
    for i in range(3): os.dup2(tty, i)
    if sys.argv[1]:
        r, w = os.pipe()
        os.write(w, sys.argv[1].encode())
        os.close(w)
        os.dup2(r, 0)
    os.execvp(sys.argv[3], sys.argv[3:])
def fail(what):
    print(what)
    os.kill(pid, 9)
    os._exit(1)
# read until text is shown and there is nothing else to show
def wait(text):
    out, limit = b"", time.time() + 40
    while time.time() < limit:
        if select.select([fd], [], [], 1)[0]: out += os.read(fd, 65536)
        elif text in out: return
    fail("not shown: " + text.decode())
def wait_stop():
    limit = time.time() + 40
    while time.time() < limit:
        if select.select([fd], [], [], 0.2)[0]: os.read(fd, 65536)
        p, status = os.waitpid(pid, os.WNOHANG | os.WUNTRACED)
        if p: return status
    fail("it does not stop")
wait(b"NORMAL")
show("start")
os.write(fd, b":! sh '${NAME}'_ext.sh\n")
wait(b"Press ENTER")
print(open("'${NAME}'_ext").read(), end="")
os.write(fd, b"\n")
wait(b"NORMAL")
show("back")
if sys.argv[2] == "stop":
    os.write(fd, b"\x1a")
    if not os.WIFSTOPPED(wait_stop()): fail("it ended")
    show("stopped")
    os.kill(pid, signal.SIGCONT)
    wait(b"NORMAL")
    show("fg")
os.write(fd, b":q!\n")
if not os.WIFEXITED(wait_stop()): fail("it did not end")
print("end", "same" if termios.tcgetattr(tty) == initial else "different")' "$1" $2 $RUN ../src/sc-im ${NAME}.sc --nodebug
}

# modes that a external command gets
echo 'echo external $(stty -a < /dev/tty | grep -o -- "-\?\(icanon\|isig\|iexten\)") > '${NAME}'_ext' > ${NAME}_ext.sh

START='start -icanon isig -iexten\nexternal isig icanon iexten\nback -icanon isig -iexten'
STOP_FG='stopped icanon isig iexten\nfg -icanon isig -iexten'
assert "modes '' stop" "$START\n$STOP_FG\nend same"
assert "modes '' valgrind" "$START\nend same"
check_vallog curses
# the same if stdin is a pipe
assert "modes 'LET A1=5' stop" "$START\n$STOP_FG\nend same"
assert "modes 'LET A1=5' valgrind" "$START\nend same"
check_vallog curses

rm -f ${NAME}_ext ${NAME}_ext.sh
assert_end ${NAME}
