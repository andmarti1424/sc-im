#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# deleted cells: what depends on them is evaluated (issues 618, 866), undo and redo. formulas that use other cells when a condition changes. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test52

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# configuration of this test: options and Lua scripts
export XDG_CONFIG_HOME=$PWD/${NAME}_conf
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


### formulas that use other cells when a condition changes: they are evaluated after them
# $1 content of the file $2 commands $3 expected. The result has to be the same with RECALC
test_eval() {
    echo -e "$1" > ${NAME}_in.sc
    CMD="$2"
    assert "output ${NAME}_in.sc \"\$CMD\"" "$3"
    check_vallog
    CMD="${2/GETNUM/RECALC\\nRECALC\\nGETNUM}"
    assert "output ${NAME}_in.sc \"\$CMD\"" "$3"
    check_vallog
}
A2='FILL A0:A0 2 1\n'
for f in '@if(A0>5,1,B0)' 'A0>5?1:B0'; do
    test_eval "let A0 = 8\nlet B0 = A0+1\nlet C5 = $f"                          "${A2}GETNUM C5"                    '3'
    test_eval "let A0 = 8\nlet C0 = $f\nlet B0 = A0+1"                          "${A2}GETNUM C0"                    '3'
    test_eval "let A0 = 8\nlet B0 = A0+1\nlet C5 = $f\nlet D9 = C5*10"          "${A2}GETNUM D9"                    '30'
    # and the new dependency remains
    test_eval "let A0 = 8\nlet B0 = A0+1\nlet C5 = $f"                          "${A2}FILL B0:B0 50 1\nGETNUM C5"   '50'
done
F='let A0 = 8\nlet B0 = A0+1\nlet B1 = A0+2\nlet C5 = '
test_eval "$F@if(A0>5,1,@sum(B0:B1))"                                           "${A2}GETNUM C5"                    '7'
test_eval "$F@if(A0>5,1,@sum(B0:B1))"                                           "${A2}FILL B0:B0 50 1\nGETNUM C5"   '54'
test_eval "$F@if(A0>5,1,@sum(B0:B1))"                                           "${A2}FILL B1:B1 50 1\nGETNUM C5"   '53'
test_eval "$F@if(A0>5,B1,@max(B0:B1))"                                          "${A2}FILL B0:B0 50 1\nGETNUM C5"   '50'
test_eval "$F@if(A0>5,@sum(B0:B1),7)"                                           "${A2}FILL B0:B0 50 1\nFILL A0:A0 9 1\nFILL B1:B1 1 1\nGETNUM C5" '51'
test_eval "$F@if(A0>5,1,@index(B0:B1,2))"                                       "${A2}FILL B1:B1 50 1\nGETNUM C5"   '50'
test_eval 'let A0 = 0\nlet B0 = A0-1\nlet C5 = A0&B0'                           'FILL A0:A0 1 1\nGETNUM C5'         '0'
test_eval 'let A0 = 1\nlet B0 = A0-1\nlet C5 = A0|B0'                           'FILL A0:A0 0 1\nGETNUM C5'         '1'
test_eval 'let A0 = 0\nlet B0 = 5\nlet B1 = A0+7\nlet C5 = @nval("B",A0)'       'FILL A0:A0 1 1\nGETNUM C5'         '8'
test_eval 'let A0 = 8\nlet B0 = @if(A0>5,1,C0)\nlet C0 = @if(A0>5,1,D0)\nlet D0 = @if(A0>5,1,E0)\nlet E0 = A0+3' "${A2}GETNUM B0:E0" '5\n5\n5\n5'
test_eval 'let A0 = 8\nlet E0 = @if(A0>5,1,D0)\nlet D0 = @if(A0>5,1,C0)\nlet C0 = @if(A0>5,1,B0)\nlet B0 = A0+3' "${A2}GETNUM B0:E0" '5\n5\n5\n5'
# texts
T='let A0 = 8\nleftstring B0 = @fmt("%.0f",A0)\nleftstring B1 = "x"\nleftstring C5 = '
for f in '@if(A0>5,"a",B0)' '@if(A0>5,"a",@stindex(B0:B1,1))' '"p"#@if(A0>5,"a",B0)'; do
    p=""; [[ "$f" == '"p"'* ]] && p="p"
    echo -e "$T$f" > ${NAME}_in.sc
    CMD="${A2}GETSTRING C5\nFILL A0:A0 3 1\nGETSTRING C5\nFILL A0:A0 9 1\nGETSTRING C5"
    assert "output ${NAME}_in.sc \"\$CMD\"" "${p}2\n${p}3\n${p}a"
    check_vallog
done
# only one of the branches is used in each case, so it is not a circular reference. and a real one does not hang
test_eval 'let A0 = 8\nlet B0 = @if(A0>5,1,C0)\nlet C0 = @if(A0>5,B0,2)'        'GETNUM B0:C0'                      '1\n1'
echo -e 'let A0 = 8\nlet B0 = @if(A0>5,1,@sum(C0:C1))\nlet C0 = B0+1' > ${NAME}_in.sc
assert "output ${NAME}_in.sc \"${A2}RECALC\nGETNUM A0\" | tail -1" '2'
check_vallog
# when loading, and with RECALC, the order does not matter either
test_eval 'let A0 = @if(A1>5,1,@if(B1>5,A3,A2))\nlet A1 = A4\nlet A2 = A1+1\nlet A3 = A2+1\nlet A4 = 2\nlet B1 = A3*2' 'GETNUM A0:A3' '4\n2\n3\n4'
rm -f ${NAME}_in.sc

### with the interface. $1 keys $2 expected
test_keys() {
    KEYS="$1"' gg :e!\x20csv\x20'${NAME}'_out.csv\n :q!\n'
    assert "keys ${2} '' \"\$KEYS\" ''" "$3"
    check_vallog curses
}
S=${NAME}.sc
BASE='1.00,5.00\n2.00\n3.00\n\n,6.00,7.00,10.00'
DEL='1.00,5.00\n\n3.00\n\n,4.00,5.00,10.00'
# issue 618: a cell that is used just by a range
for del in x dd; do
    test_keys "$del"                $S "$DEL"
    test_keys "$del u"              $S "$BASE"
    # the formulas that depend on it were lost
    test_keys "$del u \\x12"        $S "$DEL"
    test_keys "$del u \\x12 u"      $S "$BASE"
    test_keys "$del =9\\n"          $S '1.00,5.00\n9.00\n3.00\n\n,13.00,14.00,10.00'
    test_keys "$del =9\\n u"        $S "$DEL"
    test_keys "$del =9\\n $del u u" $S "$DEL"
    test_keys "$del k yy j p"       $S '1.00,5.00\n1.00\n3.00\n\n,5.00,6.00,10.00'
    test_keys "$del k yy j p u"     $S "$DEL"
    test_keys "$del k yy j p u \\x12" $S '1.00,5.00\n1.00\n3.00\n\n,5.00,6.00,10.00'
    test_keys "v j $del"            $S '1.00,5.00\n\n\n\n,1.00,2.00,10.00'
    test_keys "v j $del u"          $S "$BASE"
    test_keys "v j $del u \\x12 u"  $S "$BASE"
done
# with a condition
echo -e 'let A0 = 8\nlet B0 = A0+10\nlet B1 = @if(A0>5,1,B0)\ngoto A0' > ${NAME}_in.sc
test_keys 'x'                       ${NAME}_in.sc ',10.00\n,10.00'
test_keys '=2\n'                    ${NAME}_in.sc '2.00,12.00\n,12.00'
rm -f ${NAME}_in.sc

### issue 866: deleting a cell does not evaluate the ones that do not depend on it
printf '#!/bin/sh\necho x >> %s_count\necho 7\n' ${NAME} > ${NAME}_ext
chmod +x ${NAME}_ext
echo -e "let A0 = 1\nlet A1 = 2\nlet C0 = @ston(@ext(\"./${NAME}_ext\",A0))\ngoto A1" > ${NAME}_in.sc
# $1 keys $2 number of times that the command is run: once when loading
test_runs() {
    rm -f ${NAME}_count
    KEYS="$1 :q!\n"
    assert "keys ${NAME}_in.sc '' \"\$KEYS\" ''; grep -c x ${NAME}_count" "$2"
    check_vallog curses
}
test_runs ''            1
test_runs 'x'           1
test_runs 'dd'          1
test_runs 'l x l x'     1
test_runs 'x u'         1
test_runs 'k x'         2
test_runs 'k dd'        2
rm -f ${NAME}_ext ${NAME}_count

if grep -q '^-DXLUA$' <<< "$(../src/sc-im --version 2>&1)"; then
    echo 'sc.lsetstr(sc.curcol(), sc.currow(), "hi")' > $XDG_CONFIG_HOME/sc-im/lua/${NAME}.lua
    echo -e "let A0 = 1\nlet A1 = 2\nleftstring C0 = @lua(\"${NAME}.lua\",0)\ngoto C0" > ${NAME}_in.sc
    test_keys 'h h j x'     ${NAME}_in.sc '1.00'
    test_keys 'h h j dd'    ${NAME}_in.sc '1.00'
    test_keys 'h x'         ${NAME}_in.sc '1.00\n2.00'
    rm -f $XDG_CONFIG_HOME/sc-im/lua/${NAME}.lua
fi

rm -f ${NAME}_in.sc ${NAME}_out.csv ${NAME}_cmds
rm -rf ${NAME}_conf
assert_end ${NAME}
