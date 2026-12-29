#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# functions that work with dates: errors shown when loading a file, and cells that depend on them (issue 923),
# dates out of range, numeric formulas entered as text (issue 868), and export of cells with text and date (issue 875)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test38

# UTC-3, without daylight saving time
export TZ=ART3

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

# $1 file $2 commands. Print the output, without the name of the sheet ONE in the formulas
output() {
    echo -e "$2" > ${NAME}_cmds
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | grep -v '^$\|Interp\|Change: \|Writing file' | sed 's/{"ONE"}!//g'
    rm ${NAME}_cmds
}

# $1 file. $2 keys to send, separated by a space. each one is sent when nothing else is shown. Print the content of ${NAME}_out.csv. python is used just to have a terminal
keys() {
    rm -f ${NAME}_out.csv
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm"
    os.environ["LC_ALL"] = "C.UTF-8"
    os.execvp(sys.argv[2], sys.argv[2:])
keys = [k.encode().decode("unicode_escape").encode("latin1") for k in sys.argv[1].split(" ")]
out, limit = b"", time.time() + 25
while time.time() < limit:
    if not select.select([fd], [], [], 0.2)[0]:
        # nothing else to show: it is waiting for keys
        if keys and b"ONE" in out: os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$2" $(eval echo $VALGRIND_CMD) ../src/sc-im $1 --nodebug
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
    KEYS="$1"' :e!\x20csv\x20test38_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "$KEYS"' "$2"
    check_vallog curses
}

# $1 content of a file. $2 commands. $3 expected output
test_file() {
    echo -e "$1" > ${NAME}_in.sc
    CMD="$2"
    assert 'output ${NAME}_in.sc "$CMD"' "$3"
    check_vallog
    rm ${NAME}_in.sc
}

### issue 923: load a file where @dts is evaluated before the cells it needs. nothing has to be shown
test_output 'GETNUM B1:C4'                              '2024\n11\n2024\n12\n2025\n1\n2025\n2'
test_output 'LET C1=1\nRECALC\nGETNUM B1:C4'            '2024\n1\n2024\n2\n2024\n3\n2024\n4'
test_file 'let A0 = @tts(B0-1,0,0)\nlet B0 = 3' 'GETNUM A0' '7200'
test_file 'let A0 = @dts(2024,1,B0)\nlet B0 = 5' 'GETNUM A0' '1704423600'
test_file 'leftstring A0 = @date(@dts(B0,C0,1),"%Y/%m")\nlet B0 = 2024\nlet C0 = 3' 'GETSTRING A0' '2024/03'
# a date that is really wrong has to be shown, and just once
test_file 'let A0 = @dts(2024,13,1)\nlet B0 = 5' 'GETNUM A0:B0' '@dts: invalid argument or date out of range\nERROR\n5'
test_file 'let A0 = @dts(2024,1,B0)\nlet B0 = 0' 'GETNUM A0' '@dts: day = 0, possible error\nERROR'
test_file 'let A0 = @tts(30,0,0)' 'GETNUM A0' '@tts: Invalid argument\nERROR'
# other errors of the file are still shown
test_file 'let A0 = )\nlet B0 = 5' 'GETNUM B0' 'syntax error: let A0 = )\n5'
# errors once it is loaded
test_output 'LET F1=@dts(2024,13,1)\nLET F2=@tts(30,0,0)' '@dts: invalid argument or date out of range\n@tts: Invalid argument'

### issue 868
test_output 'LET F1=@dts(1976,12,14)\nLET F2=@tts(8,20,45)\nLET F3=@year(F1)*100+@month(F1)\nLET F4=@day(F1)\nLET F5=@hour(F1+F2)\nLET F6=@minute(F1+F2)\nLET F7=@second(F1+F2)\nRECALC\nGETNUM F1:F7' '219380400\n30045\n197612\n14\n8\n20\n45'
test_output 'LEFTSTRING F1=@date(@dts(1976, 12, 14))\nLEFTSTRING F2=@date(@dts(1976,12,14),"%d/%m/%Y")\nRECALC\nGETSTRING F1:F2' 'Tue Dec 14 00:00:00 1976\n14/12/1976'
test_output 'LEFTSTRING F1=@date(@dts(1976,12,14),"")#"x"\nLEFTSTRING F2=@date(@dts(1976,12,14),D9)\nRECALC\nGETSTRING F1:F2' 'x\nTue Dec 14 00:00:00 1976'
# numeric formulas entered as text. the content of the cell is not lost
MSG="Illegal string expression\\nThe formula is numeric, and not a text. Enter it with '='"
for f in '@now' '@tts(8,20,45)' '@year(1708588800)' '@dts(1976,12,14)' 'B1+1'; do
    test_output "LEFTSTRING F1=\"a\"\nLEFTSTRING F1=$f\nGETSTRING F1" "$MSG\na"
done
# first second of the epoch
test_file 'let A0 = 1' 'LET F1=@year(0)\nLET F2=@month(0)\nLET F3=@day(0)\nLET F4=@hour(0)\nRECALC\nGETNUM F1:F4' '1969\n12\n31\n21'
test_output 'LET F1=@year(-1)\nLET F2=@year(0)\nLET F3=@hour(3600)\nRECALC\nGETNUM F1:F3' '1969\n1969\n22'
# dates out of range. they were a segfault
for f in year month day hour minute second; do
    test_output "LET F1=@$f(10^20)\nLET F2=1\nGETNUM F2" "@$f: date out of range\n1"
done
test_output 'LET F1=@year(0-10^300)\nLET F2=1\nGETNUM F2' '@year: date out of range\n1'
test_output 'LEFTSTRING F1=@date(10^20,"%Y")\nLET F2=1\nGETNUM F2' '@date: date out of range\n@date: date out of range\n1'
test_file 'let A0 = @year(B0)\nlet B0 = 10^20' 'GETNUM A0' '@year: date out of range\nERROR'

### issue 875: export. $1 cells. $2 format. $3 expected file
test_export() {
    echo -e "$1" > ${NAME}_in.sc
    CMD="EXECUTE \"e! $2 test38_out.csv\""
    assert 'output ${NAME}_in.sc "$CMD"; cat ${NAME}_out.csv' "File \"test38_out.csv\" written\n$3"
    check_vallog
    rm -f ${NAME}_in.sc ${NAME}_out.csv
}
D='let A0 = 1709607600\nfmt A0 "d%b-%Y"'
for type in label leftstring rightstring; do
    test_export "$type A0 = \"3/5/2024\"\n$D" txt '  Mar-2024'
    test_export "$type A0 = \"3/5/2024\"\n$D" csv 'Mar-2024'
    test_export "$type A0 = \"3/5/2024\"\n$D" mkd '|   Mar-2024 |\n|-----------:|'
done
# text and number, and just text, are not modified
test_export 'leftstring A0 = "ab"\nlet A0 = 5' txt 'ab    5.00'
test_export 'leftstring A0 = "ab"\nfmt A0 "d%Y"' txt 'ab        '
test_export 'leftstring A0 = "ab"' txt 'ab        '
# date out of range in a cell with format. the number is shown
for type in txt csv mkd; do
    echo -e 'let B0 = 10^20\nlet A0 = B0\nfmt A0 "d%Y"\nformat A 10 2 0' > ${NAME}_in.sc
    CMD="EXECUTE \"e! $type test38_out.csv\""
    assert 'output ${NAME}_in.sc "$CMD"; grep -c 1e+20 ${NAME}_out.csv' "File \"test38_out.csv\" written\n1"
    check_vallog
    rm -f ${NAME}_in.sc ${NAME}_out.csv
done

### with the keyboard
test_keys() {
    KEYS="$2"' :e!\x20csv\x20test38_out.csv\n :q!\n'
    FILE=$1
    assert 'keys $FILE "$KEYS"' "$3"
    check_vallog curses
}
# no key has to be pressed to open the file, and a change gets to all the rows
echo -e "$(cat ${NAME}.sc)\nfmt A1 \"d%Y%m\"\nfmt A2 \"d%Y%m\"\nfmt A3 \"d%Y%m\"\nfmt A4 \"d%Y%m\"" > ${NAME}_in.sc
test_keys ${NAME}_in.sc '=1\n'          '\n202401,2024.00,1.00\n202402,2024.00,2.00\n202403,2024.00,3.00\n202404,2024.00,4.00'
test_keys ${NAME}_in.sc '=1\n =12\n'  '\n202412,2024.00,12.00\n202501,2025.00,1.00\n202502,2025.00,2.00\n202503,2025.00,3.00'
# show a date out of range
echo -e 'newsheet "ONE"\nlet A0 = 10^20\nfmt A0 "d%Y"\nlet B0 = 3' > ${NAME}_in.sc
test_keys ${NAME}_in.sc 'l h l =4\n'    '1e+20,4.00'

rm -f ${NAME}_in.sc ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
