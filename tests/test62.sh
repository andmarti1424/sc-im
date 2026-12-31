#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# external commands run with :! when they can not be executed. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test62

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

# change the cell A1 and run a external command. $1 command, as it is typed after ":"
# print what the command shows, the changes that are found while sc-im waits for ENTER, and the content of the sheet after it
external() {
    rm -rf ${NAME}_cache; mkdir ${NAME}_cache
    echo ":old command" > ${NAME}_cache/sc-iminfo
    python3 -c 'import fcntl, os, pty, re, select, struct, sys, termios, time
name, command = sys.argv[1:3]
backup, history = "." + name + ".sc.bak", name + "_cache/sc-iminfo"
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"], os.environ["LC_ALL"], os.environ["XDG_CACHE_HOME"] = "xterm", "C.UTF-8", name + "_cache"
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
        elif text in out: return out
    fail("not shown: " + text.decode())
def children():
    n = 0
    for p in os.listdir("/proc"):
        try: n += p.isdigit() and int(open("/proc/%s/stat" % p).read().rsplit(")", 1)[1].split()[1]) == pid
        except OSError: pass
    return n
wait(b"NORMAL")
os.write(fd, b"j=7\n")
wait(b"NORMAL")
open(backup, "w").write("backup\n")
os.write(fd, b":" + command.encode() + b"\n")
out = wait(b"Press ENTER to return.")
# only the text after the last sequence that ncurses writes when it leaves the screen
out = re.split(rb"\x1b(?:\[[0-9;?]*[A-Za-z]|[()].|[=>78])", out)[-1].decode().replace("\r", "")
print(out.replace("Press ENTER", "\nPress ENTER").replace("\n\n", "\n").strip())
print("children", children())
print("history", "same" if open(history).read() == ":old command\n" else "changed")
print("backup", open(backup).read().strip() if os.path.exists(backup) else "removed")
os.write(fd, b"\n")
wait(b"NORMAL")
os.write(fd, b":e! csv %s_out.csv\n" % name.encode())
wait(b"NORMAL")
os.write(fd, b":q!\n")
limit = time.time() + 40
while time.time() < limit:
    if select.select([fd], [], [], 0.2)[0]:
        try: os.read(fd, 65536)
        except OSError: pass
    p, status = os.waitpid(pid, os.WNOHANG)
    if p: break
else: fail("it did not end")
print("status", os.waitstatus_to_exitcode(status))' ${NAME} "$1" $(eval echo $VALGRIND_CMD) ../src/sc-im ${NAME}.sc --nodebug
    cat ${NAME}_out.csv
    rm -rf ${NAME}_out.csv ${NAME}_cache .${NAME}.sc.bak
}

# $1 command. $2 what it shows, with a line break at the end
test_external() {
    CMD="$1"
    assert 'external "$CMD"' "$2Press ENTER to return.\nchildren 0\nhistory same\nbackup backup\nstatus 0\n1.00\n7.00"
    check_vallog curses
}

### commands that can not be executed: the reason is shown, and nothing else changes
test_external "! ${NAME}_none"              "${NAME}_none: No such file or directory\n"
test_external "! ${NAME}_none with args"    "${NAME}_none: No such file or directory\n"
test_external "! ./${NAME}.sc"              "./${NAME}.sc: Permission denied\n"
test_external '! '                          'No command to execute\n'
test_external '!'                           'No command to execute\n'

### commands that can be executed
test_external '! echo some text'            'some text\n'
test_external '!pwd'                        "$(pwd)\n"
# the command does not show anything, or fails
test_external '! true'                      ''
test_external '! false'                     ''

assert_end ${NAME}
