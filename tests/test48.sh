#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# text entered in cells with a date, @filename, number of times that @ext runs its command, and errors of Lua scripts

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test48

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# configuration of this test: options and Lua scripts
export XDG_CONFIG_HOME=${NAME}_conf # short, as Lua cuts the long paths in its messages
mkdir -p $XDG_CONFIG_HOME/sc-im/lua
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
    KEYS="$1"' :e!\x20csv\x20test48_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "$KEYS"' "$2"
    check_vallog curses
}

# $1 keys. $2 expected content of the sheet
test_keys() {
    # gg, so no range is selected: if not, just the range would be exported
    KEYS="$1"' gg :e!\x20csv\x20test48_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "" "$KEYS" ""' "$2"
    check_vallog curses
}

export TZ=UTC

# $1 locale. $2 cell and text that is entered, as A0=text. $3 expected text shown for that cell. $4 expected message
test_date() {
    CELL=${2%%=*}
    echo -e "RIGHTSTRING $CELL=\"${2#*=}\"\nEXECUTE \"e! csv ${NAME}_out.csv\"" > ${NAME}_cmds
    MSGS=$(LC_ALL=$1 ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | grep 'not a date' || true)
    COL=1; [ $CELL == B0 ] && COL=2
    assert "head -1 ${NAME}_out.csv | cut -d, -f$COL" "$3"
    assert 'echo $MSGS' "$4"
    rm -f ${NAME}_out.csv ${NAME}_cmds
}

### dates. the format of the C locale is %m/%d/%y
NOT='is not a date (%m/%d/%y). Nothing changed'
test_date C 'A0=09/30/20'       '30/09/2020'
test_date C 'A0=9/3/01'         '03/09/2001'
# the year with 4 digits. it was cut, so this was 2020
test_date C 'A0=09/30/2001'     '30/09/2001'
test_date C 'A0=12/31/1999'     '31/12/1999'
test_date C 'A0=02/29/2020 '    '29/02/2020'
# not a date. what was in the cell remains
for text in 'hello' '09/30/01 note' '30/09/2001' '02/30/2001' '02/29/2021' '99/99/99' '12' '09/30' '9/3/201' '9/3/20011' '2001-09-08'; do
    test_date C "A0=$text"      '09/09/2001' "A0: $text $NOT"
done
# the format of the cell is used too, if it can not be confused with the one of the locale
test_date C 'B0=2020-12-31'     '2020-12-31'
test_date C 'B0=12/31/2020'     '2020-12-31'
test_date C 'B0=2020-13-31'     '2001-09-09' "B0: 2020-13-31 $NOT"
for loc in $(locale -a | grep -i '^es_AR.utf-*8$'); do
    test_date $loc 'A0=08/09/2001'  '08/09/2001'
    test_date $loc 'A0=25/12/99'    '25/12/1999'
    test_date $loc 'B0=2001-09-08'  '2001-09-08'
done

export LC_ALL=C
# the text and the undo list do not change either
test_output 'RIGHTSTRING A0="09/30/2020"\nRIGHTSTRING A0="x"\nGETSTRING A0\nGETNUM A0' "A0: x $NOT\n09/30/2020\n1601424000"
test_output 'RIGHTSTRING A0="09/30/2020"\nRIGHTSTRING A0="x"\nUNDO\nGETNUM A0'  "A0: x $NOT\n1000000000"
# with no format, or with other one, it is just a text
test_output 'RIGHTSTRING C0="hello"\nGETNUM C0\nGETSTRING C0'       '5\nhello'
# the content of a file is not modified, whatever the order of the lines is
echo -e 'let A0 = 1000000000\nfmt A0 "d%Y"\nleftstring A0 = "hello"\nleftstring A1 = "hello"\nlet A1 = 1000000000\nfmt A1 "d%Y"' > ${NAME}_in.sc
assert 'output ${NAME}_in.sc "GETNUM A0:A1\nGETSTRING A0"'      '1000000000\n1000000000\nhello'
check_vallog
rm ${NAME}_in.sc
# :datefmt just converts the texts that are dates
test_output 'RIGHTSTRING D0="30/12/2001"\nRIGHTSTRING D1="hello"\nLET D2=7\nRIGHTSTRING D2="31/02/2001"\nRIGHTSTRING D3="1/2/99"\nDATEFMT D0:D3 "%d/%m/%Y"\nGETNUM D0:D3\nGETSTRING D1:D1\nGETFMT D1' \
    'D1: hello is not a date (%d/%m/%Y). Nothing changed\nD2: 31/02/2001 is not a date (%d/%m/%Y). Nothing changed\n1009670400\n7\n917827200\nhello'

### @filename
echo -e 'leftstring A0 = @filename(0)\nleftstring A1 = @filename(B0)\nlet B0 = C0*1\nlet C0 = 0\nleftstring A2 = @upper(@filename(0))' > ${NAME}_in.sc
assert 'output ./${NAME}_in.sc "GETSTRING A0:A2"'               "${NAME}_in.sc\n${NAME}_in.sc\nTEST48_IN.SC"
check_vallog
assert 'output ./${NAME}_in.sc "FILL C0:C0 1 1\nGETSTRING A1"'  "./${NAME}_in.sc"
check_vallog
rm ${NAME}_in.sc

### @ext
echo -e "#!/usr/bin/env bash\necho x >> $PWD/${NAME}_count\necho \$1\$2" > ${NAME}_ext
chmod +x ${NAME}_ext
EXT="@ext(\"$PWD/${NAME}_ext r\","
KEXT="@ext(\"$PWD/${NAME}_ext\\x20r\"," # to send it as keys
# $1 content of the file. $2 commands. $3 expected output, and then the number of times that the command was run
test_ext() {
    echo -e "$1\nlet B1 = 1\nlet B2 = 2" > ${NAME}_in.sc
    rm -f ${NAME}_count
    touch ${NAME}_count
    CMD="$2"
    assert 'output ${NAME}_in.sc "$CMD" | grep -v "Running external"; grep -c x ${NAME}_count' "$3"
    check_vallog
    rm -f ${NAME}_in.sc ${NAME}_count
}
A="leftstring A0 = $EXT B1)"
test_ext "$A"                       'GETSTRING A0'              'r1\n1'
test_ext "let A0 = @ston(@substr($EXT B1),2,2))"  'GETNUM A0'   '1\n1'
test_ext "$A\nleftstring A1 = $EXT B2)\nleftstring A2 = A0#A1" 'GETSTRING A0:A2' 'r1\nr2\nr1r2\n2'
test_ext ''     "LEFTSTRING A0=$EXT B1)\nRECALC\nGETSTRING A0"  'r1\n2'
test_ext ''     "LET A0=@ston(@substr($EXT B1),2,2))\nGETNUM A0" '1\n1'
test_ext "$A"                       'RECALC\nGETSTRING A0'      'r1\n2'
test_ext "$A"                       'FILL B1:B1 7 1\nGETSTRING A0' 'r7\n2'
test_ext "$A"                       'FILL B2:B2 7 1\nGETSTRING A0' 'r1\n1'
test_ext "$A"                       'DELETEROW 2\nGETSTRING A0' 'r1\n2'
test_ext "$A\nlet C5 = 1\nlet D5 = 1" 'DELETECOL C\nGETSTRING A0' 'r1\n2'
# disabled: just one warning
mv $XDG_CONFIG_HOME/sc-im/scimrc ${NAME}_rc
echo -e "$A\nlet B1 = 1" > ${NAME}_in.sc
assert 'output ${NAME}_in.sc "GETNUM B1"' 'Warning: external functions disabled; using null value\n1'
mv ${NAME}_rc $XDG_CONFIG_HOME/sc-im/scimrc
check_vallog
rm ${NAME}_in.sc

# with the interface. $1 keys. $2 expected content of the sheet, and then the number of times that the command was run
test_ext_keys() {
    echo -e "let B1 = 1\n$A\ngoto C0" > ${NAME}_in.sc
    KEYS="$1"' gg :e!\x20csv\x20test48_out.csv\n :q!\n'
    rm -f ${NAME}_count
    assert 'keys ${NAME}_in.sc "" "$KEYS" ""; grep -c x ${NAME}_count' "$2"
    check_vallog curses
    rm -f ${NAME}_in.sc ${NAME}_count
}
test_ext_keys '=5\n'                    'r1,,5.00\n,1.00\n1'
test_ext_keys "<\"${KEXT}4)\n"             'r1,,r4\n,1.00\n2'
test_ext_keys "<\"${KEXT}4)\n u"           'r1\n,1.00\n2'
test_ext_keys "<\"${KEXT}4)\n u \\x12"   'r1,,r4\n,1.00\n3' # redo runs it again
test_ext_keys 'j h =8\n'                'r8\n,8.00\n2'
test_ext_keys 'j j j dr'                'r1\n,1.00\n2'
rm -f ${NAME}_ext

### Lua. the first letter of the message was lost
FEATURES=$(../src/sc-im --version 2>&1) # not with a pipe: grep -q closes it before sc-im ends
if grep -q '^-DXLUA$' <<< "$FEATURES"; then
    echo 'error("bad")' > $XDG_CONFIG_HOME/sc-im/lua/${NAME}.lua
    test_output "RIGHTSTRING E9=@lua(\"${NAME}.lua\",1)\nGETNUM C0" "FATAL ERROR: lua_pcall() failed: $XDG_CONFIG_HOME/sc-im/lua/${NAME}.lua:1: bad\n5"
    rm -f $XDG_CONFIG_HOME/sc-im/lua/${NAME}.lua
fi

rm -f ${NAME}_out.csv ${NAME}_cmds
rm -rf ${NAME}_conf
assert_end ${NAME}
