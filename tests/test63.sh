#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# texts with double quotes: functions, commands, files and keyboard. the expected results are the ones of Excel and LibreOffice for the same
# formulas: LEN, MID, SUBSTITUTE, UPPER, EXACT and &. in the .sc files and in the formulas a quote is written as \" (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test63

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# configuration of this test: options and Lua scripts
export XDG_CONFIG_HOME=$PWD/${NAME}_conf
mkdir -p $XDG_CONFIG_HOME/sc-im/lua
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

# $1 file. $2 keys sent before sc-im starts. $3 keys to send, separated by a space. Print the content of ${NAME}_out.csv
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


test_output() {
    CMD="$2"
    assert "output $1 \"\$CMD\"" "$3"
    check_vallog
}
F=${NAME}.sc
### the quote is just one character
NUMS='7\n5\n11\n1\n1\n5\n7'
TEXTS='5" pipe\n"all"\nc:\\dir\\file'
RESULTS='5" |\n5in pipe\n"ALL"\n5" pipe"all"\n5" "i"e\n"yes"'
ALL='GETNUM B0:B6\nGETSTRING A0:A2\nGETSTRING C0:C5\nGETNUM D1'
test_output $F "$ALL"                                       "$NUMS\n$TEXTS\n$RESULTS\n2"
test_output $F "RECALC\n$ALL"                               "$NUMS\n$TEXTS\n$RESULTS\n2"
# it is written as \" in the formulas
test_output $F 'GETEXP B3\nGETEXP C1\nGETEXP C5'            '@slen("\\"")\n@replace(A0,"\\"","in")\n@if(@eqs(A1,"\\"all\\""),"\\"yes\\"","no")'
### save and load
test_output $F "EXECUTE \"w! ${NAME}_1.sc\""                "File \"${NAME}_1.sc\" written"
assert "grep '^leftstring A' ${NAME}_1.sc"                  'leftstring A0 = "5\\" pipe"\nleftstring A1 = "\\"all\\""\nleftstring A2 = "c:\\dir\\file"'
test_output ${NAME}_1.sc "$ALL"                             "$NUMS\n$TEXTS\n$RESULTS\n2"
test_output ${NAME}_1.sc "EXECUTE \"w! ${NAME}_2.sc\""      "File \"${NAME}_2.sc\" written"
assert "cmp ${NAME}_1.sc ${NAME}_2.sc"                      ''
rm -f ${NAME}_1.sc ${NAME}_2.sc
### commands
test_output $F 'LEFTSTRING A0="x"\nUNDO\nRECALC\nGETSTRING A0\nGETNUM B0\nREDO\nRECALC\nGETSTRING A0\nGETNUM B0'  '5" pipe\n7\nx\n1'
test_output $F 'YANKAREA {"Sheet1"}!A0:A1 "a"\nGOTO H0\nPASTEYANKED {"Sheet1"} 0 "a"\nGETSTRING H0:H1'  '5" pipe\n"all"'
test_output $F 'GOTO "\\"all\\""\nGOTO "5\\" pipe"\nGOTO "5\\" other"'  'String not found'
test_output $F 'CCOPY A0:A1'                                '5" pipe   \n"all"     Content copied to clipboard'
CMD='LEFTSTRING H0="k"\nLET I0=1\nLEFTSTRING H1="x\\"y"\nLET I1=2\nLEFTSTRING H2="x\\"y"\nLET I2=3\nsubtotal H0:I2 H "@sum" I\nRECALC\nGETSTRING H1:H4\nGETNUM I1:I4'
assert 'output $F "$CMD" | grep -v "^Removed formulas"' '+@sum(k)\nx"y\nx"y\n+@sum(x"y)\n1\n2\n3\n5'
check_vallog
### Lua scripts get and set the text as it is
if grep -q '^-DXLUA$' <<< "$(../src/sc-im --version 2>&1)"; then
    echo 'sc.lsetstr(7, 0, "a\"b"); return string.len(sc.lgetstr(0, 0)) .. sc.lgetstr(0, 1)' > $XDG_CONFIG_HOME/sc-im/lua/${NAME}.lua
    test_output $F "LEFTSTRING E0=@lua(\"${NAME}.lua\",0)\nRECALC\nGETSTRING E0\nLET I0=@slen(H0)\nRECALC\nGETNUM I0\nGETSTRING H0" '7"all"\n3\na"b'
    rm -f $XDG_CONFIG_HOME/sc-im/lua/${NAME}.lua
fi
### with the keyboard. $1 keys $2 expected cell A0, as it is saved
test_keys() {
    KEYS="$1"' :w!\x20'${NAME}'_out.sc\n :q!\n'
    assert "keys ${NAME}_in.sc '' \"\$KEYS\" ''; grep 'A0 = ' ${NAME}_out.sc" "$2"
    check_vallog curses
    rm -f ${NAME}_out.sc
}
echo 'goto A0' > ${NAME}_in.sc
PIPE='A0 = "5\\" pipe"'
test_keys '\\5"\x20pipe\n'                                  "label $PIPE"
test_keys '<5"\x20pipe\n'                                   "leftstring $PIPE"
# the backslash can be written too, as in the files
test_keys '\\5\\"\x20pipe\n'                                "label $PIPE"
# at the beginning it is needed, as \" is used to enter a formula
test_keys '\\\\"all"\n'                                     'label A0 = "\\"all\\""'
test_keys '\\"@upper("a\\"b")\n'                            'label A0 = @upper("a\\"b")'
# edit the text, and change nothing
printf 'leftstring A0 = "5\\" pipe"\ngoto A0\n' > ${NAME}_in.sc
test_keys 'E \n'                                            "leftstring $PIPE"
printf 'leftstring A0 = "\\"all\\""\ngoto A0\n' > ${NAME}_in.sc
test_keys 'E \n'                                            'leftstring A0 = "\\"all\\""'
rm -f ${NAME}_in.sc ${NAME}_cmds

rm -rf ${NAME}_conf
assert_end ${NAME}
