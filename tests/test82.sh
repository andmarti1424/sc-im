#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# a file that was not loaded completely is not overwritten, unless ! is used, as in Vim. Issue #908. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test82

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



I=${NAME}_in.csv
O=${NAME}_out.csv
# a file with 3 rows, and 710 columns in the first one. just 702 can be loaded
big() { python3 -c 'print(",".join(str(i) for i in range(1, 711))); print("2\n3")' > $I; cp $I ${NAME}_in_copy; }
# if the file is the original one, or its columns in each row
state() { if cmp -s $I ${NAME}_in_copy; then echo original; else awk -F, '{print NF}' $I | paste -sd' '; fi; }
LOADED="Warning: the file has 710 columns, and just the first 702 were loaded"
REFUSED='The file was not loaded completely. Use "!" to overwrite it, and lose the rest'
# $1 commands. $2 expected
script() {
    CMD=$1
    assert 'run $I "$CMD"'                                 "$2"
    check_vallog
}

### it is not written
for c in w wq x; do
    big
    script "EXECUTE \"$c\"\nGETNUM A1"                     "$LOADED\n$REFUSED\n2"
    assert 'state'                                         'original'
done
# neither if something was changed
big
script 'LET A1=5\nEXECUTE "w"'                             "$LOADED\n$REFUSED"
assert 'state'                                             'original'

### with ! it is written. then what is loaded is all the file, so it can be saved again
for c in 'w!' 'wq!' 'x!'; do
    big
    script "EXECUTE \"$c\""                                "$LOADED\nFile \"$I\" written"
    assert 'state'                                         '702 1 1'
done
assert 'ls | grep "^!\|^q!" || true'                       ''
big
script 'EXECUTE "w!"\nLET A1=5\nEXECUTE "w"'               "$LOADED\nFile \"$I\" written\nFile \"$I\" written"
assert 'state; sed -n 2p $I'                               '702 1 1\n5.00'

### with other name, the original one is not modified
big
script "EXECUTE \"w $O\"\nLET A1=5\nEXECUTE \"w\""         "$LOADED\nFile \"$O\" written\nFile \"$O\" written"
assert 'state; sed -n 2p $O'                               'original\n5.00'
rm -f $O
script "EXECUTE \"file $O\"\nEXECUTE \"w\""                "$LOADED\nFile name set to \"$O\"\nFile \"$O\" written"
assert 'state'                                             'original'
# and going back to the first one, it is still protected
rm -f $O
script "EXECUTE \"w $O\"\nEXECUTE \"file $I\"\nEXECUTE \"w\""  "$LOADED\nFile \"$O\" written\nFile name set to \"$I\"\n$REFUSED"
assert 'state'                                             'original'
# the name of a file that exists needs ! too, as always
script "EXECUTE \"w $I\""                                  "$LOADED\nFile already exists. Use \"!\" to force rewrite."
assert 'state'                                             'original'

### files that are loaded completely are saved without !
echo -e '1,2\n3' > ${NAME}_in2.csv
script "EXECUTE \"load! ${NAME}_in2.csv\"\nEXECUTE \"w\""  "$LOADED\nFile \"${NAME}_in2.csv\" written"
assert 'state; cat ${NAME}_in2.csv'                        'original\n1.00,2.00\n3.00'
assert 'run ${NAME}_in2.csv "EXECUTE \"w\""'               "File \"${NAME}_in2.csv\" written"
check_vallog

### rows, in a sc file
echo -e 'let A0 = 1\nlet A65536 = 2' > ${NAME}_in.sc
assert 'run ${NAME}_in.sc "EXECUTE \"w\""; cat ${NAME}_in.sc'  "Warning: the file has 65537 rows, and just the first 65536 were loaded\n$REFUSED\nlet A0 = 1\nlet A65536 = 2"
check_vallog

### with the interface
big
assert 'keys $I "\x20 :wq\r :x\r :q!\r" | grep -aq "not loaded completely" && echo shown'  'shown'
check_vallog curses
assert 'state'                                             'original'
# these ones also quit
for c in 'wq!' 'x!'; do
    big
    K=":$c\r"
    assert 'keys $I "\x20 $K" > /dev/null; state'          '702 1 1'
    check_vallog curses
done
echo 'let A0 = 7' > ${NAME}_in.sc
assert 'keys ${NAME}_in.sc ":wq!\r" > /dev/null; grep "^let" ${NAME}_in.sc'  'let A0 = 7'
check_vallog curses

clean
assert_end ${NAME}
