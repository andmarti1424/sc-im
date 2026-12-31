#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# files are not overwritten with other format: xls, txt, and files that could not be opened (issue 625). (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test57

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


# ESC is sent first, as sc-im waits for a key when it shows an error while loading.
# open a file, change a cell, save it and quit. $1 name $2 content $3 content once saved. if not set, the file has to be the same
# $4 commands to save and quit
test_wq() {
    printf -- "$2" > "$1"
    assert "keys $1 \$'\x1b' '\\\\hi\n ${4-:wq\n} :q!\n' ''; cat $1" "${3-$2}"
    check_vallog curses
    rm -f "$1"
}
F=${NAME}_f

### what can not be saved, or was not opened, is not changed
for ext in xls XLS ods docx xlsm dat; do
    test_wq $F.$ext "a file\n"
    test_wq $F.$ext "a file\n" "a file\n" ':w\n :x\n'
done
test_wq $F "a file without extension\n"
# a xlsx that can not be opened. the ones with a password are like this
test_wq $F.xlsx "not a zip\n"

### but they can be saved with other name
printf 'a file\n' > $F.docx
keys $F.docx '' '\x1b \\hi\n :w!\x20'$F'.sc\n :q!\n' '' > /dev/null
check_vallog curses
assert "cat $F.docx; grep -c 'label A0 = \"hi\"' $F.sc" 'a file\n1'
rm -f $F.docx $F.sc

### the error is shown
printf 'a file\n' > $F.docx
assert "output $F.docx 'EXECUTE \"w\"'"         '"'$F'.docx" is not a sc-im compatible file\nThere is no filename'
check_vallog
rm -f $F.docx
assert "output ${NAME}.sc 'EXECUTE \"w! $F.xls\"'; ls $F.xls 2> /dev/null || true" "Cannot save '$F.xls': XLS files can only be read. Save it as .xlsx"
check_vallog
assert "output ${NAME}.sc 'EXECUTE \"w! $F.ods\"'; ls $F.ods 2> /dev/null || true" "Cannot save '$F.ods' file. ODS file saving is not yet supported."
check_vallog

### files that do not exist yet can be saved
for name in $F.sc $F $F.dat; do
    keys $name '' '\x1b \\hi\n :w\n :q\n' '' > /dev/null
    check_vallog curses
    assert "grep -c 'label A0 = \"hi\"' $name" '1'
    rm -f $name
done
keys $F.csv '' '\x1b \\hi\n :w\n :q\n' '' > /dev/null
check_vallog curses
assert "cat $F.csv" 'hi'
rm -f $F.csv
if grep -q '^-DXLSX_EXPORT$' <<< "$(../src/sc-im --version 2>&1)"; then
    keys $F.xlsx '' '\x1b \\hi\n :w\n :q\n' '' > /dev/null
    check_vallog curses
    assert "head -c 2 $F.xlsx" 'PK'
    rm -f $F.xlsx
fi
# saved with a longer name than the one it was opened with
LONG=$F$(printf 'x%.0s' $(seq 150)).dat
keys $F '' '\x1b \\hi\n :w\x20'$LONG'\n :q\n' '' > /dev/null
check_vallog curses
assert "grep -c 'label A0 = \"hi\"' $LONG" '1'
rm -f $LONG

### txt files are saved as they were
test_wq $F.txt 'a,b\nc,"d,e"\n'                 'hi,b\nc,"d,e"\n'
printf 'a;b\nc;d,e\n' > $F.txt
assert "$VALGRIND_CMD ../src/sc-im $F.txt --txtdelim=';' --nocurses --nodebug --quit_afterload <<< 'EXECUTE \"w! $F.txt\"' > /dev/null 2>&1; cat $F.txt" 'a;b\nc;"d,e"'
check_vallog
rm -f $F.txt

### the other formats
test_wq $F.csv 'a,b\nc,d\n'                     'hi,b\nc,d\n'
test_wq $F.tsv 'a\tb\nc\td\n'                   'hi\tb\nc\td\n'
for ext in md mkd markdown; do
    printf '| a | b |\n|---|---|\n| c | d |\n' > $F.$ext
    keys $F.$ext '' '\x1b \\hi\n :wq\n :q!\n' '' > /dev/null
    check_vallog curses
    assert "tr -d ' ' < $F.$ext | tr -s '-'" '|hi|b|\n|:-:|:-|\n|c|d|'
    rm -f $F.$ext
done

### with :load too
printf 'a file\n' > $F.docx
keys ${NAME}.sc '' ':load\x20'$F'.docx\n \\hi\n :wq\n :q!\n' '' > /dev/null
check_vallog curses
assert "cat $F.docx; grep -c 'let A0 = 1' ${NAME}.sc" 'a file\n1'

rm -f $F* ${NAME}_cmds
assert_end ${NAME}
