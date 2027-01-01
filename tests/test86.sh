#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# Lua scripts that are not found, and the example of a script. Issue #733. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test86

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



if ! grep -q '^-DXLUA$' <<< "$FEATURES"; then
    echo "${NAME}: Lua not compiled in. Skipped."
    clean
    exit 0
fi

F=${NAME}_in.sc
O=${NAME}_out.sc
LUA=$XDG_CONFIG_HOME/sc-im/lua
mkdir -p $LUA
SHARE=$(../src/sc-im --version 2>&1 | sed -n 's/^-DHELP_PATH *"*\([^"]*\)"*$/\1/p')
# $1 name of the script. it says where it has to be
missing() { echo "Lua script \"$1\" not found in $LUA/ or ${SHARE:-/usr/local/share/sc-im}/lua/"; }
# $1 commands. $2 expected
script() {
    CMD=$1
    assert 'run $F "$CMD"'                                 "$2"
    check_vallog
}

echo 'let A0 = 1' > $F
### a message is shown if the script is not found
script 'RIGHTSTRING B0=@lua("no.lua",0)\nGETNUM A0'        "$(missing no.lua)\n1"
script 'LET B0=@ston(@lua("no.lua",1))\nGETNUM A0'         "$(missing no.lua)\n1"
script 'RIGHTSTRING B0=@lua("../no.lua",0)\nGETNUM A0'     "$(missing ../no.lua)\n1"
# the current directory is not used, as it is said in the help
echo 'return "x"' > ${NAME}_in.lua
script "RIGHTSTRING B0=@lua(\"${NAME}_in.lua\",0)\nGETNUM A0"  "$(missing ${NAME}_in.lua)\n1"
# it is not repeated each time that the cell is evaluated, but it is if it is entered again
script 'RIGHTSTRING B0=@lua("no.lua",0)\nRECALC\nRECALC\nGETNUM A0'  "$(missing no.lua)\n1"
script 'RIGHTSTRING B0=@lua("no.lua",0)\nRIGHTSTRING B0=@lua("no.lua",0)\nGETNUM A0'  "$(missing no.lua)\n$(missing no.lua)\n1"
# there is no message if it is found
echo 'sc.lsetstr(1,1,"Some text")' > $LUA/yes.lua
script 'RIGHTSTRING B0=@lua("yes.lua",0)\nGETSTRING B1'    'Some text'
# scripts are disabled
script 'SET NOEXEC_LUA\nRIGHTSTRING B0=@lua("no.lua",0)\nGETNUM A0'  'Execution of LUA scripts disabled\n1'

### a file. once for each script, no matter how many cells use it
echo 'let A0 = 1
leftstring B0 = @lua("no.lua",0)
leftstring B1 = @lua("no.lua",1)
leftstring B2 = @lua("other.lua",0)
leftstring B3 = @lua("no.lua",0)' > $F
script 'GETNUM A0'                                         "$(missing no.lua)\n$(missing other.lua)\n1"

### triggers
echo 'let A0 = 1' > $F
script 'TRIGGER A0 "mode=W type=LUA file=no.lua function=trg"\nLET A0=5\nGETNUM A0\nLET A0=6\nGETNUM A0' "Trigger was set\n$(missing no.lua)\n5\n$(missing no.lua)\n6"
echo 'function trg(c, r) sc.lsetnum(c, r + 1, sc.lgetnum(c, r) * 2) end' > $LUA/trg.lua
script 'TRIGGER A0 "mode=W type=LUA file=trg.lua function=trg"\nLET A0=5\nGETNUM A0:A1'  'Trigger was set\n5\n10'

### without XDG_CONFIG_HOME
CONF=$XDG_CONFIG_HOME
unset XDG_CONFIG_HOME
assert 'HOME=$PWD/$CONF run $F "RIGHTSTRING B0=@lua(\"no.lua\",0)"'  "Lua script \"no.lua\" not found in ~/.config/sc-im/lua/ or ${SHARE:-/usr/local/share/sc-im}/lua/"
check_vallog
export XDG_CONFIG_HOME=$CONF

### with the interface
echo 'leftstring B0 = @lua("no.lua",0)' > $F
assert 'keys $F "\x20 :q!\r" | grep -aqF "Lua script \"no.lua\" not found in " && echo shown'  'shown'
check_vallog curses

### the example, as it is said in its README: the script asks for a text when the sheet is opened
cp ../examples/lua/macro.lua $LUA/
# the text is asked before the sheet is shown
ask() { sed 's/b"NORMAL" in out/b"type a text" in out/' <<< "$(declare -f keys)"; }
# print some cells of the exported file
cells() { python3 -c 'import csv, sys
t = list(csv.reader(open(sys.argv[1])))
for r, c in (0, 0), (1, 1), (2, 1), (5, 1), (1, 5), (22, 2), (10, 10), (20, 20): print(t[r][c])
print(float(t[4][1]) > 20) # the number of columns' $1; }
assert 'eval "$(ask)"; keys ../examples/lua/test.sc "hola\r :e!\x20csv\x20${NAME}_out.csv\r :q!\r" > /dev/null; cells ${NAME}_out.csv'  'hola\nString from Lua\nC5 is column 2 and row 5\n15.00\n15.00\n75.00\n1.00\n121.00\nTrue'
check_vallog curses
# without the script
rm $LUA/macro.lua
assert 'run ../examples/lua/test.sc "GETNUM F1"'           "$(missing macro.lua)\n15"
check_vallog

clean
assert_end ${NAME}
