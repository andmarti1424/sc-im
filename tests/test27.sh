#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# undo and redo of commands that move cells: all the formulas have to be restored as they were

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test27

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

# print the sheets and cells of the file that was saved
cells() {
    [ -f ${NAME}_out.sc ] || return 0
    sed -n -e 's/{"Sheet1"}!//g' -e '/^\(movetosheet\|let\|leftstring\|rightstring\) /p' ${NAME}_out.sc
}

# $1 file $2 commands. Print the output, without the name of the first sheet in the formulas
output() {
    echo -e "$2" | eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload 2>&1 | grep -v '^$\|Interp\|Change: \|written' | sed 's/{"Sheet1"}!//g'
}

# $1 keys to send. python is used just to have a terminal
keys() {
    rm -f ${NAME}_out.sc
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm"
    os.execvp(sys.argv[2], sys.argv[2:])
out, sent, limit = b"", False, time.time() + 60
while time.time() < limit:
    if not select.select([fd], [], [], 0.2)[0]:
        # nothing else to show: it is waiting for keys
        if not sent and b"Sheet1" in out:
            os.write(fd, sys.argv[1].encode())
            sent = True
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$1" $(eval echo $VALGRIND_CMD) ../src/sc-im ${NAME}.sc --nodebug
    cells
}
# $1 commands. $2 expected output
test_output() {
    CMD="$1"
    assert 'output ${NAME}.sc "$CMD"' "$2"
    check_vallog
}

# $1 commands. $2 expected cells once saved
test_saved() {
    rm -f ${NAME}_out.sc
    CMD="$1\nEXECUTE \"w! ${NAME}_out.sc\""
    assert 'output ${NAME}.sc "$CMD" > /dev/null; cells' "$2"
    check_vallog
}

# $1 keys. $2 expected cells once saved
test_keys() {
    KEYS="$1"$':w! test27_out.sc\n:q!\n'
    assert 'keys "$KEYS"' "$2"
    check_vallog curses
}

# $1 keys. Print the cells once saved, the columns that are hidden, and the values
after() {
    rm -f ${NAME}_out.sc ${NAME}_out.csv
    keys "$1"$':w! test27_out.sc\n:e! csv test27_out.csv\n:q!\n' > /dev/null
    cells
    grep '^hide' ${NAME}_out.sc
    cat ${NAME}_out.csv
}

# print the values after loading the file that was saved
reloaded() {
    echo -e "RECALC\nEXECUTE \"e! csv ${NAME}_in.csv\"" | ../src/sc-im ${NAME}_out.sc --nocurses --quit_afterload > /dev/null 2>&1
    cat ${NAME}_in.csv
    rm -f ${NAME}_in.csv
}

# the content of the file, as it is saved
ORI="$(after '')"
rm ${NAME}_vallog
assert 'echo "$ORI" | grep -c "^[lr].* = "' "32"

# $1 keys to get to a cell. $2 command
# u: everything has to be as before. redo: same as after the command
test_undo() {
    # valgrind is used just for the last one, that includes the others
    local VG="$VALGRIND_CMD"
    VALGRIND_CMD=''
    RES="$(after "$1$2")"
    # the command has to do something
    assert '[ "$RES" != "$ORI" ] && echo ok' "ok"
    # when cells are deleted, the value of the formulas that refer to them is not checked
    FILTER='cat'
    case "$2" in *dr*|*dc*|sk|sh) FILTER="grep '^[a-z]'";; esac
    # the values that are shown have to be the same than those of the saved file once it is loaded
    # (except the texts, since they are not the same if there is an @err)
[ "$FILTER" != 'cat' ] || assert 'reloaded | sed "s/,[xyz]*$//"' "$(sed 's/,[xyz]*$//' ${NAME}_out.csv)"
    KEYS="$1$2u";            assert 'after "$KEYS"' "$ORI"
    KEYS="$1$2u"$'\x12';     assert 'after "$KEYS" | eval $FILTER' "$(echo "$RES" | eval $FILTER)"
    VALGRIND_CMD="$VG"
    KEYS="$1$2u"$'\x12u';    assert 'after "$KEYS"' "$ORI"
    check_vallog curses
}

# rows
for i in 'gg0' 'gg0j' 'gg0jj' 'gg0jjjj'; do
    test_undo "$i" 'dr'
    test_undo "$i" 'ir'
done
test_undo 'gg0'  '2dr'
test_undo 'gg0j' '2dr'
test_undo 'gg0j' 'or'

# columns
for i in 'gg0' 'gg0l' 'gg0lll'; do
    test_undo "$i" 'dc'
    test_undo "$i" 'ic'
done
test_undo 'gg0l' '2dc'
test_undo 'gg0l' 'oc'

# shift cells and ranges
for i in 'sj' 'sk' 'sh' 'sl'; do
    test_undo 'gg0' "$i"
    test_undo 'gg0jl' "$i"
    test_undo 'gg0jvjl' "$i"
done

# delete cells
test_undo 'gg0j' 'dd'
test_undo 'gg0vjl' 'x'

# paste rows and columns
test_undo 'gg0j' 'yrp'
test_undo 'gg0j' '2yrjjp'
test_undo 'gg0l' 'ycp'

# new content. what depends on it has to be updated
test_undo 'gg0jj' '=A0+3'$'\n'
test_undo 'gg0'   '=50'$'\n'
test_undo 'gg0'   'x'
test_undo 'gg0ll' '=@sum(A0:B1)'$'\n'

# several commands, and other changes before and after
for i in 'drdr' 'icjir' 'irjdr' 'icllic' 'drjp' 'ldclp' 'jdr=5'$'\n''dr' '=9'$'\n''jdrjir'; do
    VG="$VALGRIND_CMD"; VALGRIND_CMD=''
    RES="$(after "gg0$i")"
    case "$i" in *$'\n'*) n=3;; *) n=2;; esac
    U="$(printf 'u%.0s' $(seq $n))"; R="$(printf '\x12%.0s' $(seq $n))"
    KEYS="gg0$i$U";     assert 'after "$KEYS"' "$ORI"
    KEYS="gg0$i$U$R";   assert 'after "$KEYS" | grep "^[a-z]"' "$(echo "$RES" | grep '^[a-z]')"
    VALGRIND_CMD="$VG"
    KEYS="gg0$i$U$R$U"; assert 'after "$KEYS"' "$ORI"
    check_vallog curses
done

rm -f ${NAME}_out.sc ${NAME}_out.csv
assert_end ${NAME}
