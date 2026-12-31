#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# the cells that depend on other ones are evaluated once and only once after each command, no matter how many commands were run before. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test71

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


test_output() {
    CMD="$1"
    assert 'output ${NAME}.sc "$CMD"' "$2"
    check_vallog
}

# $1 keys. $2 expected content of the sheet
test_keys() {
    KEYS="$1"' gg :e!\x20csv\x20'${NAME}'_out.csv\n :q!\n'
    assert 'keys ${NAME}.sc "" "$KEYS" ""' "$2"
    check_vallog curses
}

# A0 to A2 are 1, 2, 3. B0 is A0+A1, B1 is B0+A2, B2 is @sum(A0:B1), C0 is B1+B1, C1 is B0+C0, C2 is C0+C1+B2
# the values are 3, 6, 12, 12, 15, 39
test_output 'GETNUM B0\nGETNUM B1\nGETNUM B2\nGETNUM C0\nGETNUM C1\nGETNUM C2'  '3\n6\n12\n12\n15\n39'

### many commands, one after the other. The expected values do not come from sc-im: they are calculated here, evaluating
### each formula from the beginning. $1 seed. $2 number of commands
cat > ${NAME}_model.py << 'EOF'
import random, re, sys
R = random.Random(int(sys.argv[1]))
CELLS = [c + str(r) for c in 'ABC' for r in range(3)]
sheet = {'A0': 1, 'A1': 2, 'A2': 3, 'B0': 'A0+A1', 'B1': 'B0+A2', 'B2': '@sum(A0:B1)', 'C0': 'B1+B1', 'C1': 'B0+C0', 'C2': 'C0+C1+B2'}

def needs(f): # cells that a formula uses
    if type(f) == int: return []
    m = re.match(r'@sum\((.)(.):(.)(.)\)', f)
    if m: return [c for c in CELLS if m[1] <= c[0] <= m[3] and m[2] <= c[1] <= m[4]]
    return f.replace('-', '+').split('+')

def value(s, c):
    f = s[c]
    if type(f) == int: return f
    if f[0] == '@': return sum(value(s, n) for n in needs(f))
    return eval(re.sub('[ABC][0-2]', lambda m: '(%d)' % value(s, m[0]), f))

def circular(s, c, start=None):
    return any(n == (start or c) or circular(s, n, start or c) for n in needs(s[c]))

done, undone, commands, expected = [], [], [], []
while len(commands) < int(sys.argv[2]) * 2:
    kind = R.random()
    if kind < 0.15 and done:
        undone.append(sheet); sheet = done.pop(); command = 'UNDO'
    elif kind < 0.25 and undone:
        done.append(sheet); sheet = undone.pop(); command = 'REDO'
    else:
        new = dict(sheet)
        if kind < 0.7: c = R.choice(CELLS[:3]); new[c] = R.randrange(-50, 50)
        else:
            c = R.choice(CELLS)
            new[c] = R.choice(['%s+%s', '%s-%s']) % (R.choice(CELLS), R.choice(CELLS)) if R.random() < 0.7 else R.choice(['@sum(A0:A2)', '@sum(A0:B1)', '@sum(B0:B2)'])
        if any(circular(new, x, x) for x in [c]) or max(abs(value(new, x)) for x in CELLS) > 10**6: continue
        done.append(sheet); undone = []; sheet = new; command = 'LET %s=%s' % (c, new[c])
    c = R.choice(CELLS)
    commands += [command, 'GETNUM ' + c]
    expected.append(str(value(sheet, c)))
for c in CELLS: commands.append('GETNUM ' + c); expected.append(str(value(sheet, c)))
open(sys.argv[3], 'w').write('\\n'.join(commands))
open(sys.argv[4], 'w').write('\\n'.join(expected))
EOF
for seed in 1 2 3 4 5 6; do
    python3 ${NAME}_model.py $seed 200 ${NAME}_c ${NAME}_e
    CMD=$(cat ${NAME}_c)
    assert 'output ${NAME}.sc "$CMD"'                       "$(cat ${NAME}_e)"
    check_vallog
done
rm -f ${NAME}_model.py ${NAME}_c ${NAME}_e

### a long chain: each cell is the previous one plus 1. Row 299 is A0+299, and the sum is 300*A0 + 299*300/2
CMD='LET E0=A0\n'
for i in $(seq 299); do CMD="${CMD}LET E$i=E$((i-1))+1\n"; done
test_output "${CMD}LET F0=@sum(E0:E299)\nGETNUM E299\nGETNUM F0\nLET A0=10\nGETNUM E299\nGETNUM F0\nUNDO\nGETNUM E299\nGETNUM F0"  '300\n45150\n309\n47850\n300\n45150'
# from the last one to the first one
CMD=
for i in $(seq 100 -1 1); do CMD="${CMD}LET E$i=E$((i-1))+1\n"; done
test_output "${CMD}LET E0=A0\nGETNUM E100\nLET A0=5\nGETNUM E100"  '101\n105'

### cells of other sheet
test_output 'LET D0={"Two"}!A0+C2\nGETNUM D0\nLET A0=2\nGETNUM D0\nMOVETOSHEET "Two"\nLET A0=200\nMOVETOSHEET "ONE"\nGETNUM D0'  '139\n147\n247'
# a sheet that is created after many commands
test_output 'LET A0=2\nLET A0=3\nLET A0=1\nNEWSHEET "New"\nMOVETOSHEET "New"\nLET A0={"ONE"}!B0\nLET A1=A0+1\nMOVETOSHEET "ONE"\nLET A0=8\nMOVETOSHEET "New"\nGETNUM A1'  '11'

### with autocalc off, the values change with RECALC
test_output 'SET noautocalc\nLET A0=4\nGETNUM C2\nRECALC\nGETNUM C2'  '39\n63'

### circular references do not change the other cells
{ cat ${NAME}.sc; echo -e 'let E0 = E1+1\nlet E1 = E0+1\nlet E2 = A0+1'; } > ${NAME}_in.sc
assert 'output ${NAME}_in.sc "LET A0=5\nLET E1=E0+A0\nLET A0=6\nGETNUM E2\nGETNUM B1" | grep -v "^Circular reference"'  '7\n11'
check_vallog
rm -f ${NAME}_in.sc
assert "output ${NAME}.sc 'LET A0=B1+1\nGETNUM A2' | sed 's/ (cell.*//' | uniq"  'Circular reference in eval\n3'
check_vallog

### with the keyboard: change A0, undo, redo, delete it, and paste it
test_keys '=4\n'                                            '4.00,6.00,18.00\n2.00,9.00,24.00\n3.00,21.00,63.00'
test_keys '=4\n u'                                          '1.00,3.00,12.00\n2.00,6.00,15.00\n3.00,12.00,39.00'
test_keys '=4\n u \x12'                                     '4.00,6.00,18.00\n2.00,9.00,24.00\n3.00,21.00,63.00'
test_keys '=4\n x'                                          ',2.00,10.00\n2.00,5.00,12.00\n3.00,9.00,31.00'
test_keys 'j yy k p'                                        '2.00,4.00,14.00\n2.00,7.00,18.00\n3.00,15.00,47.00'

rm -f ${NAME}_out.csv ${NAME}_cmds
assert_end ${NAME}
