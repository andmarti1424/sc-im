#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# external functions, @ext (issue 638): results, memory, the last result when they are disabled, and number of executions

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test33

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# configuration of this test: options
export XDG_CONFIG_HOME=$PWD/${NAME}_conf
mkdir -p $XDG_CONFIG_HOME/sc-im
echo 'set external_functions' > $XDG_CONFIG_HOME/sc-im/scimrc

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
    echo -e "$2" | eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload 2>&1 | grep -v '^$\|Interp\|Change: \|written\|Running external' | sed 's/{"Sheet1"}!//g'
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
    KEYS="$1"$':w! test33_out.sc\n:q!\n'
    assert 'keys "$KEYS"' "$2"
    check_vallog curses
}

EXT='@ston(@ext("echo",A1))'

### results
printf '#!/bin/sh\necho 1\n' > ${NAME}_script; chmod +x ${NAME}_script
test_output 'LET A0=@ston(@ext("./test33_script",A1))\nGETEXP A0\nRECALC\nGETNUM A0' '@ston(@ext("./test33_script",A1))\n1'
rm ${NAME}_script
test_output "LET A0=$EXT\nRECALC\nGETNUM A0\nLET A1=8\nRECALC\nGETNUM A0" '5\n8'
test_output "LET A0=$EXT+@ston(@ext(\"echo\",A1+1))\nRECALC\nGETNUM A0" '11'
test_output 'LEFTSTRING A0=@ext("seq -s, ",A1)\nRECALC\nGETSTRING A0\nLET A1=12\nRECALC\nGETSTRING A0\nLET A1=2\nRECALC\nGETSTRING A0' '1,2,3,4,5\n1,2,3,4,5,6,7,8,9,10,11,12\n1,2'
test_output 'LEFTSTRING B0="echo"\nLEFTSTRING A0=@ext(B0,A1)\nRECALC\nGETSTRING A0' '5'
test_output 'LET A0=@ston(@ext("true",A1))\nRECALC\nGETNUM A0' "$(printf 'Warning: external function returned nothing\\n%.0s' 1 2)0"

### the formula is copied: undo, redo, paste, and changes in the cells it needs
test_output "LET A0=$EXT\nUNDO\nREDO\nRECALC\nGETNUM A0" '5'
test_output "LET A0=$EXT\n$(printf 'UNDO\\nREDO\\n%.0s' 1 2 3 4 5)RECALC\nGETNUM A0" '5'
test_output "LET A0=$EXT\nLET A0=3\nGETNUM A0\nUNDO\nRECALC\nGETNUM A0\nGETEXP A0" "3\n5\n$EXT"
test_output "LET A0=$EXT\n$(printf 'LET A1=%s\\n' 1 2 3 4 5 6)RECALC\nGETNUM A0" '6'
for i in a c; do
    test_output "LET A0=$EXT\nYANKAREA {\"Sheet1\"}!A0:A0 \"a\"\nGOTO B0\nLET B1=7\nPASTEYANKED {\"Sheet1\"} 0 \"$i\"\nRECALC\nGETNUM B0" "$([ $i == a ] && echo 5 || echo 7)"
done
test_output "LET A0=$EXT\nDELETEROW 1\nGETEXP A0\nUNDO\nRECALC\nGETNUM A0" '@ston(@ext("echo",@ref))\n5'
test_output "LEFTSTRING A0=@ext(\"echo\"#\" x\",A1)\nUNDO\nREDO\nLET A1=6\nRECALC\nGETSTRING A0" 'x 6'

### when they are disabled the last result is used, also in the copies of the formula
OFF='SET external_functions=0'
test_last() {
    CMD="$1"
    assert 'output ${NAME}.sc "$CMD" | grep -v "^Warning: external functions disabled"' "$2"
    check_vallog
}
test_last "LET A0=$EXT\nRECALC\n$OFF\nRECALC\nGETNUM A0" '5'
test_last "LET A0=$EXT\nRECALC\n$OFF\nLET A0=1\nUNDO\nRECALC\nGETNUM A0" '5'
test_last "LET A0=$EXT\nRECALC\n$OFF\nLET B0=1\nUNDO\nREDO\nLET A0=1\nUNDO\nREDO\nUNDO\nRECALC\nGETNUM A0" '5'
test_last "LET A0=$EXT\nRECALC\nYANKAREA {\"Sheet1\"}!A0:A0 \"a\"\n$OFF\nGOTO B0\nPASTEYANKED {\"Sheet1\"} 0 \"a\"\nRECALC\nGETNUM A0:B0" '5\n5'
test_last "LET A0=$EXT\nRECALC\n$OFF\nDELETEROW 1\nUNDO\nRECALC\nGETNUM A0" '5'
test_last "LEFTSTRING A0=@ext(\"echo\",A1)\nRECALC\n$OFF\nLET A1=9\nUNDO\nRECALC\nGETSTRING A0" '5'
# without a previous result
test_last "$OFF\nLET A0=$EXT\nRECALC\nGETNUM A0" '0'

### commands of any length. 2100 characters and 6300
A="$(printf 'a%.0s' $(seq 700))"
LONG="LEFTSTRING B0=\"echo \"\nLEFTSTRING B1=\"$A\"\nLEFTSTRING B2=\" | wc -c; true\"\nLEFTSTRING B3=B1#B1#B1\n"
test_output "${LONG}LEFTSTRING B4=B0#B3#B2\nRECALC\nLET A0=@ston(@ext(B4,A1))\nRECALC\nRECALC\nGETNUM A0" '2101'
test_output "${LONG}LEFTSTRING B4=B0#B3#B3#B3#B2\nRECALC\nLET A0=@ston(@ext(B4,A1))\nRECALC\nRECALC\nGETNUM A0" '6301'
test_output "${LONG}LEFTSTRING B4=B0#B3#B2\nRECALC\nLET A0=@ston(@ext(B4,A1))\n$OFF\nGETEXP A0" '@ston(@ext(B4,A1))'
# the result is the first line, with any length: 2100 characters, a space and the 5
test_output "${LONG}LEFTSTRING B4=B0#B3\nRECALC\nLET A0=@slen(@ext(B4,A1))\nRECALC\nRECALC\nGETNUM A0" '2102'

### number of executions, with the keyboard. $1 keys after entering the formula. $2 executions
# it is run once when entering the formula, and once more each time that all or the cell is evaluated again
test_count() {
    KEYS=$'gg0=@ston(@ext("echo x >> test33_n; echo",A1))\n'"$1"
    rm -f ${NAME}_n
    assert 'keys "$KEYS"$'"'"':w! test33_out.sc\n:q!\n'"'"' > /dev/null; wc -l < ${NAME}_n | tr -d " "' "$2"
    check_vallog curses
}
test_count ''            1
test_count 'yyjjp'       2
test_count 'yyjjPc'      2
test_count 'jjyrp'       2
test_count 'u'           1
test_count $'u\x12'      2
test_count 'ir'          2
test_count 'jjir'        2
test_count 'lic'         2
test_count 'lsj'         2
test_count 'lsl'         2
test_count 'jjjiru'      3
test_count 'lldd'        1
test_count $'jjj=1\ndr'  2
test_count $'lll=1\ndc'  2
rm -f ${NAME}_n

rm -f ${NAME}_out.sc
rm -rf ${NAME}_conf
assert_end ${NAME}
