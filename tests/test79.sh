#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# errors of the cells that are used in a text, and @count in xlsx files. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test79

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
    eval $VALGRIND_CMD ../src/sc-im $1 --nocurses --nodebug --quit_afterload <<< "$(echo -e "$2")" 2>&1 | grep -v '^$\|Interp\|Writing file\|written\|^Change: \|^Config variable' || true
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
        if keys and b"NORMAL" in out: os.write(fd, keys.pop(0))
        continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)
sys.stdout.buffer.write(out)' "$2" $(eval echo $VALGRIND_CMD) ../src/sc-im "$1" --nodebug
}

F=${NAME}_in.sc
# A0 and A4 have an error, like #DIV/0! in Excel, and A2 a reference that does not exist, like #REF!
SHEET='let A0 = 1/0
let A1 = 5
let A2 = @ref
leftstring A3 = "abc"
let A4 = A0+1
'

# $1 formula of a text. $2 what has to be seen in B0
text() {
    printf '%sleftstring B0 = %s\n' "$SHEET" "$1" > $F
    assert 'run $F "GETSTRING B0"'                         "$2"
    check_vallog
}
# $1 formula of a number. $2 its value. B0 is a text that has an error, and B1 one that has not
number() {
    printf '%sleftstring B0 = A0#"x"\nleftstring B1 = A3#"x"\nlet C0 = %s\n' "$SHEET" "$1" > $F
    assert 'run $F "GETNUM C0"'                            "$2"
    check_vallog
}

### a text that uses a cell with an error has the same error
text '@if(A0>0,"si","no")'                                 'ERROR'
text '@fmt("%.2f",A0)'                                     'ERROR'
text '@fmt("%.2f",A4)'                                     'ERROR'
text '@fmt("%.2f",A2)'                                     'REF'
text 'A0#"x"'                                              'ERROR'
text '"x"#A0'                                              'ERROR'
text 'A4#"x"'                                              'ERROR'
text 'A2#"x"'                                              'REF'
text 'A0'                                                  'ERROR'
text '@upper(A0#"x")'                                      'ERROR'
text '@substr(A0#"xyz",1,2)'                               'ERROR'
text '@substr("xyz",1,A0)'                                 'ERROR'
text '@replace(A0#"x","x","y")'                            'ERROR'
text '@sval("A",0)'                                        'ERROR'
text '@sval("A",2)'                                        'REF'
text '@stindex(A0:A3,1)'                                   'ERROR'
text '@stindex(A0:A3,3)'                                   'REF'
text '@fmt("%.0f",@sum(A0:A1))'                            'ERROR'
# just if the cell is used
text '@if(A1=5,"si",A0#"x")'                               'si'
text '@if(A1=5,A0#"x","no")'                               'ERROR'
text '@stindex(A0:A3,4)'                                   'abc'
text '@sval("A",3)'                                        'abc'
text 'A3#"x"'                                              'abcx'
text '@fmt("%.1f",A1)'                                     '5.0'

### the same with the numbers that use one of those texts
number '@slen(B0)'                                         'ERROR'
number '@eqs(B0,"x")'                                      'ERROR'
number '@ston(B0)'                                         'ERROR'
number '@if(@eqs(B0,"x"),1,2)'                             'ERROR'
number '@sum(B0:B1)'                                       'ERROR'
number '@slen(B1)'                                         '4'
number '@eqs(B1,"abcx")'                                   '1'

### texts that depend on other texts. they have a value again when the error disappears
echo 'leftstring C0 = B0#"!"
leftstring D0 = C0#"?"
let E0 = @slen(D0)
leftstring B0 = @if(A0>0,"si","no")
let A0 = 1/A1' > $F
assert 'run $F "GETSTRING B0:D0\nGETNUM E0"'                'ERROR\nERROR\nERROR\nERROR'
check_vallog
assert 'run $F "LET A1=2\nGETSTRING B0:D0\nGETNUM E0\nLET A1=0\nGETSTRING B0:D0\nGETNUM E0\nUNDO\nGETSTRING B0:D0\nGETNUM E0"'  'si\nsi!\nsi!?\n4\nERROR\nERROR\nERROR\nERROR\nsi\nsi!\nsi!?\n4'
check_vallog
# the formulas are kept, also in a file
assert 'run $F "GETEXP B0:D0\nEXECUTE \"w! ${NAME}_out.sc\""'  '@if({"Sheet1"}!A0>0,"si","no")\n{"Sheet1"}!B0#"!"\n{"Sheet1"}!C0#"?"'
check_vallog
assert 'run ${NAME}_out.sc "GETSTRING B0:D0\nGETEXP B0:D0\nLET A1=2\nGETSTRING B0:D0"'  'ERROR\nERROR\nERROR\n@if({"Sheet1"}!A0>0,"si","no")\n{"Sheet1"}!B0#"!"\n{"Sheet1"}!C0#"?"\nsi\nsi!\nsi!?'
check_vallog

### the cell can be in other sheet
printf 'newsheet "One"\nnewsheet "Two"\nmovetosheet "One"\nleftstring B0 = {"Two"}!A0#"x"\nmovetosheet "Two"\nlet A0 = 1/0\nmovetosheet "One"\n' > $F
assert 'run $F "GETSTRING B0"'                             'ERROR'
check_vallog

### exported files
printf '%sleftstring B0 = A0#"x"\nleftstring B1 = B0#"y"\nleftstring B2 = A2#"x"\nleftstring B3 = A3#"x"\n' "$SHEET" > $F
assert 'run $F "EXECUTE \"e! csv ${NAME}_out.csv\""; cat ${NAME}_out.csv'  'ERROR,ERROR\n5.00,ERROR\nREF,REF\nabc,abcx\nERROR'
check_vallog

### the screen. each file has just one of these formulas, and its value without the error is never seen
# $1 formula. $2 what has to be seen. $3 what cannot be seen
shown() {
    printf 'let A0 = %s\nlet A1 = 7654\nlet A2 = A0+1\n%s\ngoto A9\n' "${4:-1/0}" "$1" > $F
    HIDDEN=$3
    assert 'keys $F ":q!\r" | python3 -c "import sys; t = sys.stdin.buffer.read().decode(\"utf8\", \"replace\"); print(t.count(\"ERROR\"), \"$HIDDEN\" in t)"'  "$2"
    check_vallog curses
}
# A0 and A2 show ERROR too
shown 'leftstring C0 = A0#"zyx"'             '3 False'     'zyx'
shown 'leftstring C0 = A2#"zyx"'             '3 False'     'zyx'
shown 'leftstring C0 = @fmt("%.0f",A1+A2)'   '3 False'     '7655'
shown 'let C0 = @sum(A1:A2)+1000'            '3 False'     '8655'
shown 'let C0 = A2+2345'                     '3 False'     '2346'
shown 'let C0 = @sum(A1:A2)+1000'            '0 True'      '8657'    2
shown 'leftstring C0 = A2#"zyx"'             '0 True'      'zyx'     2

### @count also counts the texts, like COUNTA in Excel. COUNT counts just the numbers
if grep -q '^-DXLSX_EXPORT$' <<< "$FEATURES" && grep -q '^-DXLSX$' <<< "$FEATURES"; then
    X=${NAME}_out.xlsx
    printf 'let A0 = 1\nleftstring A1 = "abc"\nlet A3 = 4\nlet B0 = @count(A0:A3)\nlet B1 = @count(A0:A3)*2+@sum(A0:A3)\n' > $F
    assert 'run $F "GETNUM B0:B1\nEXECUTE \"set xlsx_readformulas\"\nEXECUTE \"e! xlsx $X\""'  '3\n11'
    check_vallog
    assert 'python3 -c "import re, sys, zipfile; print(*re.findall(\"<f>(.*?)</f>\", zipfile.ZipFile(sys.argv[1]).read(\"xl/worksheets/sheet1.xml\").decode()), sep=\"\\n\")" $X | tr a-z A-Z'  'COUNTA(A1:A4)\nCOUNTA(A1:A4)*2+SUM(A1:A4)'
    # and it can be read again. other programs write it in uppercase
    sheet_with() { python3 -c 'import sys, zipfile
a = zipfile.ZipFile(sys.argv[1]); b = zipfile.ZipFile(sys.argv[2], "w")
for i in a.namelist():
    d = a.read(i)
    if i.endswith("sheet1.xml"): d = d.replace(b"counta", sys.argv[3].encode())
    b.writestr(i, d)' $X ${NAME}_in.xlsx $1; }
    S='{"Sheet1"}!'
    for f in counta COUNTA COUNT; do
        sheet_with $f
        assert 'run "--xlsx_readformulas ${NAME}_in.xlsx" "GETEXP B0:B1\nGETNUM B0:B1"'  "@count(${S}A0:${S}A3)\n@count(${S}A0:${S}A3)*2+@sum(${S}A0:${S}A3)\n3\n11"
        check_vallog
    done
else echo "$NAME: xlsx not compiled in. Skipped."; fi

clean
assert_end ${NAME}
