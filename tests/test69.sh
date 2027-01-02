#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# what a sheet can not do when it is opened: run programs, write files, or change the options and mappings that can run a program. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test69

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# the configuration of this test, and the file that a program would create
export XDG_CONFIG_HOME=$PWD/${NAME}_conf
CONF=$XDG_CONFIG_HOME/sc-im
RUN=${NAME}_marker
clean() { rm -rf ${NAME}_conf ${NAME}_dir $RUN ${NAME}_in.sc ${NAME}_out.sc ${NAME}_out.csv ${NAME}_cmds; }
clean
mkdir -p $CONF/lua $CONF/module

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
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload < ${NAME}_cmds 2>&1 | grep -v '^$\|Interp\|Change: \|Writing file\|^Lua script .* not found in ' | sed 's/{"ONE"}!//g; s/{"Sheet1"}!//g'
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
        if keys and (b"NORMAL" in out or b"was ignored" in out): os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$2" "$3" "$4" $(eval echo $VALGRIND_CMD) ../src/sc-im "$1" --nodebug
    [ -f ${NAME}_out.csv ] && cat ${NAME}_out.csv
    rm -f ${NAME}_out.csv
}



# print if the program was run
ran() { if [ -e $RUN ]; then echo RUN; rm -f $RUN; else echo NOT RUN; fi; }

# $1 content of scimrc. $2 lines of the sheet. $3 commands sent with a pipe. $4 expected output
test_sheet() {
    echo -e "$1" > $CONF/scimrc
    echo -e "$2" > ${NAME}_in.sc
    CMD="$3"
    assert 'output ${NAME}_in.sc "$CMD"; ran' "$4"
    check_vallog
}

# $1 content of scimrc. $2 lines of the sheet. $3 keys. $4 expected content of the sheet, and if the program was run
test_keys() {
    echo -e "$1" > $CONF/scimrc
    echo -e "newsheet \"ONE\"\n$2" > ${NAME}_in.sc
    KEYS="$3"' gg :e!\x20csv\x20'${NAME}'_out.csv\n :q!\n'
    assert 'keys ${NAME}_in.sc "" "$KEYS" ""; ran' "$4"
    check_vallog curses
}
NOT='is not allowed in a sheet, so it was ignored'

### commands that are ignored. the rest of the sheet is loaded
SETCLIP="set default_copy_to_clipboard_cmd=\"touch $RUN; cat <\"\nset default_paste_from_clipboard_cmd=\"touch $RUN; echo 9\""
for c in "execute \"! touch $RUN\"" "execute \"e! csv $RUN\"" "execute \"w! $RUN\"" "export \"csv\" \"$RUN\"" 'ccopy A0:A0' 'cpaste' 'plot "line" A0:A0' 'fcopy' 'quit' \
    'nmap "j" "k"' 'imap "j" "k"' 'emap "j" "k"' 'vmap "j" "k"' 'cmap "j" "k"' 'nnoremap "j" "k"' 'inoremap "j" "k"' 'enoremap "j" "k"' 'vnoremap "j" "k"' 'cnoremap "j" "k"' \
    'nunmap "j"' 'iunmap "j"' 'eunmap "j"' 'vunmap "j"' 'cunmap "j"'; do
    KEY=$(echo "${c%% *}" | tr a-z A-Z)
    test_sheet "$SETCLIP" "let A0 = 5\n$c\nlet B0 = 6"      'GETNUM A0:B0'  "Line 2: $KEY $NOT\n5\n6\nNOT RUN"
done
# it is the same command with capital letters, or with blanks before it
test_sheet '' "EXECUTE \"! touch $RUN\"\nlet A0 = 5"        'GETNUM A0'     "Line 1: EXECUTE $NOT\n5\nNOT RUN"
test_sheet '' "let A0 = 5\n\n \t Execute \"! touch $RUN\""  'GETNUM A0'     "Line 3: EXECUTE $NOT\n5\nNOT RUN"
# there is just one message
test_sheet '' "let A0 = 5\nexecute \"! touch $RUN\"\nnmap \"j\" \"k\"\nset external_functions" 'GETNUM A0'  "Line 2: EXECUTE $NOT (and 2 more)\n5\nNOT RUN"

### options that can not be set in a sheet. the other ones can, even in the same line
OPT='can not be set in a sheet. Set it in scimrc'
for o in external_functions exec_lua default_copy_to_clipboard_cmd default_paste_from_clipboard_cmd default_open_file_under_cursor_cmd; do
    case $o in default*) V="=\"touch $RUN; cat <\"";; *) V='=1';; esac
    test_sheet '' "let A0 = 5\nset $o$V"                    'GETNUM A0'     "Line 2: $o $OPT\n5\nNOT RUN"
done
test_sheet '' 'set external_functions\nlet A0 = 5'          'GETNUM A0'     "Line 1: external_functions $OPT\n5\nNOT RUN"
test_sheet '' 'let A0 = 5\nlet B0 = A0*2\nset noautocalc'   'LET A0=7\nGETNUM B0'  '10\nNOT RUN'
test_sheet '' 'let A0 = 5\nlet B0 = A0*2\nset external_functions noautocalc'  'LET A0=7\nGETNUM B0'  "Line 3: external_functions $OPT\n10\nNOT RUN"
# the option keeps its value
echo > $CONF/scimrc
echo -e "set external_functions\nleftstring A0 = @ext(\"touch $RUN; echo\",1)\nlet B0 = 6" > ${NAME}_in.sc
assert 'output ${NAME}_in.sc "RECALC\nGETNUM B0" | grep -v "^Warning: external functions disabled"; ran'  "Line 1: external_functions $OPT\n6\nNOT RUN"
check_vallog
test_sheet 'set default_copy_to_clipboard_cmd="cat <"'      "set default_copy_to_clipboard_cmd=\"touch $RUN; cat <\"\nlet A0 = 5"  'CCOPY A0:A0' \
    "Line 1: default_copy_to_clipboard_cmd $OPT\n      5.00Content copied to clipboard\nNOT RUN"
# a very long value
LONG=$(printf 'x%.0s' {1..20000})
test_sheet '' "set default_copy_to_clipboard_cmd=\"$LONG\"\nlet A0 = 5"  'GETNUM A0'  "Line 1: default_copy_to_clipboard_cmd $OPT\n5\nNOT RUN"

### scimrc and the commands sent with a pipe do not have limits
test_sheet '' 'let A0 = 5'  "EXECUTE \"! touch $RUN\""      'Press ENTER to return.\nRUN'
test_sheet '' 'let A0 = 5'  "EXPORT \"csv\" \"$RUN\""       "File \"$RUN\" written\nRUN"
test_sheet "$SETCLIP" 'let A0 = 5'  'CCOPY A0:A0'           '      5.00Content copied to clipboard\nRUN'
test_sheet 'set external_functions' "leftstring A0 = @ext(\"touch $RUN; echo\",1)"  'GETSTRING A0'  'Running external function...\n1\nRUN'
test_sheet '' 'let A0 = 5'  "SET external_functions\nLEFTSTRING A0=@ext(\"touch $RUN; echo\",1)\nGETSTRING A0"  'Running external function...\n1\nRUN'
# but a sheet has them, even if it has the name of the configuration file
mkdir ${NAME}_dir
echo -e "execute \"! touch $RUN\"\nlet A0 = 5" > ${NAME}_dir/scimrc
echo > $CONF/scimrc
assert 'output ${NAME}_dir/scimrc "GETNUM A0"; ran'         "Line 1: EXECUTE $NOT\n5\nNOT RUN"
check_vallog
# or if it is loaded with :load
echo -e "newsheet \"ONE\"\nexecute \"! touch $RUN\"\nlet A0 = 5" > ${NAME}_dir/other.sc
test_keys '' 'let A0 = 1' ":load!\x20${NAME}_dir/other.sc\n \x20"  '5.00\nNOT RUN'
rm -r ${NAME}_dir

### mappings
test_keys 'nmap "Q" "=7<CR>"' 'let A0 = 1'                  'Q'             '7.00\nNOT RUN'
# a key has to be pressed to go on after the message
test_keys '' "let A0 = 1\nlet A1 = 2\nnmap \"j\" \":! touch $RUN<CR>\""  '\x20 j =3\n'  '1.00\n3.00\nNOT RUN'

### Lua scripts and C modules are not taken from the current directory
MARK="io.open('$PWD/$RUN', 'w'):close()"
mkdir -p lua module
echo "$MARK; return 'x'" > lua/${NAME}.lua
[ -e lua/init.lua ] || { INIT=1; echo "$MARK" > lua/init.lua; }
echo '#include <stdio.h>
__attribute__((constructor)) static void init(void) { FILE * f = fopen("'$PWD/$RUN'", "w"); if (f) fclose(f); }
int trg(void * p, int rw) { return 0; }' > ${NAME}_mod.c
${CC:-gcc} -shared -fPIC -o module/${NAME}.so ${NAME}_mod.c
echo '5' > ${NAME}_out.csv
echo > $CONF/scimrc
assert 'output ${NAME}_out.csv "GETNUM A0"; ran'            '5\nNOT RUN'
check_vallog
test_sheet '' "leftstring A0 = @lua(\"${NAME}.lua\",0)\nlet B0 = 6"  'GETNUM B0'  '6\nNOT RUN'
echo -e "let A0 = 5\ntrigger A0 \"mode=W type=C file=${NAME}.so function=trg\"" > ${NAME}_in.sc
assert 'output ${NAME}_in.sc "GETNUM A0" | grep -v "^Trigger could not be set"; ran'  '5\nNOT RUN'
check_vallog
echo -e "let A0 = 5\ntrigger A0 \"mode=W type=LUA file=${NAME}.lua function=trg\"\nlet A0 = 6" > ${NAME}_in.sc
assert 'output ${NAME}_in.sc "GETNUM A0" | grep -v "^0 0$"; ran'  '6\nNOT RUN'
check_vallog
# and the name can not be used to go to other directory
mkdir ${NAME}_dir
cp lua/${NAME}.lua module/${NAME}.so ${NAME}_dir
for d in "../../../${NAME}_dir" "../lua/../../../${NAME}_dir"; do
    test_sheet '' "leftstring A0 = @lua(\"$d/${NAME}.lua\",0)\nlet B0 = 6"  'GETNUM B0'  '6\nNOT RUN'
    echo -e "let A0 = 5\ntrigger A0 \"mode=W type=C file=$d/${NAME}.so function=trg\"" > ${NAME}_in.sc
    assert 'output ${NAME}_in.sc "GETNUM A0" | grep -v "^Trigger could not be set"; ran'  '5\nNOT RUN'
    check_vallog
done
rm -r ${NAME}_dir
# a very long name
echo -e "let A0 = 5\ntrigger A0 \"mode=W type=C file=$LONG.so function=trg\"\nleftstring B0 = @lua(\"$LONG\",0)" > ${NAME}_in.sc
assert 'output ${NAME}_in.sc "GETNUM A0" | grep -v "^One of the values"; ran'  '5\nNOT RUN'
check_vallog
# they are taken from the one of the configuration
mv lua/${NAME}.lua $CONF/lua
mv module/${NAME}.so $CONF/module
test_sheet '' "leftstring A0 = @lua(\"${NAME}.lua\",0)"     'GETSTRING A0'  'x\nRUN'
echo -e "let A0 = 5\ntrigger A0 \"mode=W type=C file=${NAME}.so function=trg\"" > ${NAME}_in.sc
assert 'output ${NAME}_in.sc "GETNUM A0" | grep -v "^Trigger was set"; ran'  '5\nRUN'
rm -f ${NAME}_vallog # dlopen has its own blocks
[ -z "$INIT" ] || rm lua/init.lua
rm -f ${NAME}_mod.c ${NAME}_out.csv
rmdir module 2> /dev/null || true

### the name of a file is not a command
mkdir ${NAME}_dir
for n in "x\$(touch $RUN)" "x\`touch $RUN\`"; do
    F="${NAME}_dir/$n.sc"
    echo 'let A0 = 5' > "$F"
    # the file is not opened, or it is with its name. no matter which of them, nothing is run
    assert "eval \$VALGRIND_CMD ../src/sc-im '\"\$F\"' --nocurses --nodebug --quit_afterload < /dev/null > /dev/null 2>&1; ran"  'NOT RUN'
    check_vallog
done
rm -r ${NAME}_dir
# name that begins with |. it is saved with that name
for e in sc csv; do
    F="|touch $RUN #.$e"
    [ $e == sc ] && echo -e 'newsheet "ONE"\nlet A0 = 1' > "$F" || echo 1 > "$F"
    KEYS='=3\n :w!\n :q!\n'
    assert 'keys "$(printf %q "$F")" "" "$KEYS" ""; ran; cat "$F" | grep "^let A0\|^3"'  "NOT RUN\n$([ $e == sc ] && echo 'let A0 = 3' || echo 3.00)"
    check_vallog curses
    KEYS='=3\n :e!\x20tab\n :q!\n'
    assert 'keys "$(printf %q "$F")" "" "$KEYS" ""; ran'  'NOT RUN'
    check_vallog curses
    rm -f "$F" "${F%.*}".*
done
# but it is if the user writes it as the name
test_keys '' 'let A0 = 1'  ":w!\x20\"|touch\x20$RUN;cat\x20>\x20./${NAME}_out.sc\"\n"  '1.00\nRUN'

### gf: the text of the cell is just one argument, and nothing in it is run
echo '#!/bin/sh
echo "$#:$1" > '$PWD/${NAME}_gf > ${NAME}_open
chmod +x ${NAME}_open
echo "set default_open_file_under_cursor_cmd=\"$PWD/${NAME}_open\"" > $CONF/scimrc
for t in "x; touch $RUN" "x\$(touch $RUN)" "x\`touch $RUN\`" "x' ; touch $RUN ; '" "x | touch $RUN" "x && touch $RUN" 'http://a.b/c?d=1&e=2' 'a file.txt' "it's" 'x*' '~' '$HOME'; do
    printf 'newsheet "ONE"\nleftstring A0 = "%s"\ngoto A0\n' "$t" > ${NAME}_in.sc
    KEYS='gf :q!\n'
    assert 'keys ${NAME}_in.sc "" "$KEYS" ""; ran; [ "$(cat ${NAME}_gf)" == "1:$t" ] && echo SAME || cat ${NAME}_gf'  'NOT RUN\nSAME'
    check_vallog curses
    rm -f ${NAME}_gf
done
rm -f ${NAME}_open

clean
rmdir lua 2> /dev/null || true
assert_end ${NAME}
