#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# export and copy cells that have a text and a number, or an error, and keys that are pressed when command_timeout expires

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test47

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# configuration of this test: options
export XDG_CONFIG_HOME=$PWD/${NAME}_conf
mkdir -p $XDG_CONFIG_HOME/sc-im
echo 'set default_copy_to_clipboard_cmd="cat <"' > $XDG_CONFIG_HOME/sc-im/scimrc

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

# $1 file. $2 keys that are pressed before sc-im starts. $3 keys to send, separated by a space. each one is sent when nothing else is shown.
# $4 if set, commands that sc-im receives with a pipe. Print the content of ${NAME}_out.csv. python is used just to have a terminal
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
        if keys and b"NORMAL" in out: os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$2" "$3" "$4" $(eval echo $VALGRIND_CMD) ../src/sc-im $1 --nodebug
    [ -f ${NAME}_out.csv ] && cat ${NAME}_out.csv
    rm -f ${NAME}_out.csv
}

# $1 commands. $2 expected output
test_output() {
    CMD="$1"
    assert 'output ${NAME}.sc "$CMD"' "$2"
    check_vallog
}

# $1 keys. $2 expected content of the sheet. python escapes can be used, and \x20 for a space
test_keys() {
    KEYS="$1"' :e!\x20csv\x20test47_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "$KEYS"' "$2"
    check_vallog curses
}

# $1 keys. $2 expected content of the sheet
test_keys() {
    # gg, so no range is selected: if not, just the range would be exported
    KEYS="$1"' gg :e!\x20csv\x20test47_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "" "$KEYS" ""' "$2"
    check_vallog curses
}

# $1 format. $2 content of the cells that are added. $3 expected content of the file
test_export() {
    echo -e "$2\nEXECUTE \"e! $1 ${NAME}_exp.$1\"\nGETSTRING E9" > ${NAME}_cmds
    eval $VALGRIND_CMD ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload < ${NAME}_cmds > /dev/null 2>&1
    assert "cat ${NAME}_exp.$1" "$3"
    check_vallog
    rm -f ${NAME}_exp.$1
}

### text and number: both are exported. a date is exported alone, as in the screen, and an error too
YEAR=$(date -d @1 +%Y)
test_export csv ''  "center 5.00,left 5.00,1.00,text\nERROR,right -3.00,a text that is longer than the column\n$YEAR,zero 0.00,\"comma 1,234.50\""
test_export tab ''  "center 5.00\tleft 5.00\t1.00\ttext\nERROR\tright -3.00\ta text that is longer than the column\n$YEAR\tzero 0.00\t\"comma 1,234.50\""
test_export mkd ''  "| center 5.00 |  left 5.00 |       1.00 |       text |
|-----------:|-----------:|-----------:|-----------:|
|      ERROR | right -3.00 | a text that is longer than the column |            |
|       $YEAR |  zero 0.00 | comma 1,234.50 |            |"
# a text aligned to the right is not shown together with a number, as in the screen
FILL='          '
test_export txt ''  "center5.00left  5.00      1.00      text\n     ERROR     -3.00**********$FILL\n      ${YEAR}zero  0.00**********$FILL"
test_export tex ''  "% ** sc-im spreadsheet output
\\\\begin{tabular}{cccc}
center 5.00&left 5.00&      1.00&text\\\\\\\\
ERROR&right -3.00&a text that is longer than the column&\\\\\\\\
$YEAR&zero 0.00&comma 1,234.50&
\\\\end{tabular}
% ** end of sc-im spreadsheet output"
# text formula, and special characters
test_export csv 'LET A0=6\nLEFTSTRING A0=D0#"!"\nLET B0=7\nLEFTSTRING B0="a,b"\nRECALC' "text! 6.00,\"a,b 7.00\",1.00,text\nERROR,right -3.00,a text that is longer than the column\n$YEAR,zero 0.00,\"comma 1,234.50\""
# the text of the cell is not modified when exporting
test_output 'LEFTSTRING E0="  a"\nEXECUTE "e! csv /dev/null"\nGETSTRING E0' 'Illegal numeric expression\nFile "/dev/null" written\n  a'

### clipboard
test_output 'SET copy_to_clipboard_delimited_tab=1\nCCOPY A0:D2' "Illegal numeric expression\ncenter 5.00\tleft 5.00\t1.00\ttext\nERROR\tright -3.00\ta text that is longer than the column\t\n$YEAR\tzero 0.00\tcomma 1,234.50\tContent copied to clipboard"
test_output 'CCOPY A0:B2'   "Illegal numeric expression\ncenter5.00left  5.00\n     ERROR     -3.00\n      ${YEAR}zero  0.00Content copied to clipboard"
# the columns are wider if it is needed
test_output 'SET copy_to_clipboard_wysiwyg=0\nCCOPY A0:B2' "Illegal numeric expression\n  center5.00left    5.00\n       ERROR right -3.00\n        ${YEAR}zero    0.00Content copied to clipboard"

### keys. python is used just to have a terminal
# $1 command_timeout. $2 keys that are sent, one by one. $3 how many times. $4 min and $5 max milliseconds between them. $6 mapping.
# $7 milliseconds between the keys that are sent together
# print the cell where the cursor ends
idle() {
    echo "$6" > $XDG_CONFIG_HOME/sc-im/scimrc
    echo -e "set command_timeout=$1\nlet A0 = 1\ngoto A0" > ${NAME}_in.sc
    python3 -c 'import os, pty, re, select, sys, time
name, keys, times, low, high, gap = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5]), int(sys.argv[6])
pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm"
    os.execv("../src/sc-im", ["../src/sc-im", "--nodebug", name + "_in.sc"])
def wait(secs):
    end = time.time() + secs
    while time.time() < end:
        try:
            if select.select([fd], [], [], 0.002)[0]: os.read(fd, 65536)
        except OSError: return
wait(1.5)
for i in range(times):
    wait((low + (high - low) * i / times) / 1000)
    for key in keys:
        os.write(fd, key.encode())
        wait(gap / 1000)
wait(0.1)
for key in ("=9\n", ":w! " + name + "_o.sc\n", ":q!\n"):
    for k in key: os.write(fd, k.encode()); wait(0.02)
    wait(0.3)
os.kill(pid, 9)' ${NAME} "$2" $3 $4 $5 ${7:-50}
    sed -n 's/let \(.*\) = 9$/\1/p' ${NAME}_o.sc
    rm -f ${NAME}_in.sc ${NAME}_o.sc
}
# with command_timeout=400 a key that was pressed between 400 and 600 ms after the last one was lost
assert 'idle 400 j 40 350 650'          'A40'
assert 'idle 1000 jl 12 950 1250'       'M12'
# more than one key
assert 'idle 400 jgg0l 20 350 650'      'B0'

# mappings work the same if nothing was pressed for a while
for ms in 0 1000 1600 2500; do
    assert "idle 3000 kj 2 $ms $((ms+1)) 'nnoremap \"kj\" \"ll\"'"  'E0'
done
# as in vim, mapping_timeout (1500 ms) is counted since the last key, and not since the first one of the mapping
MAP='nnoremap "lkj" "llll"'
assert "idle 3000 lkj 1 100 101 '$MAP' 50"      'E0'
assert "idle 3000 lkj 1 100 101 '$MAP' 1000"    'E0'
assert "idle 3000 lkj 1 2500 2501 '$MAP' 1000"  'E0'
# too late: the keys are run on their own. l goes to B0, and j to B1
assert "idle 3000 lkj 1 100 101 '$MAP' 2200"    'B1'

rm -f ${NAME}_out.csv ${NAME}_cmds
rm -rf ${NAME}_conf
assert_end ${NAME}
