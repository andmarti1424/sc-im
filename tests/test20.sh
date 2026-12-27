#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# paste a range transposed (Pt)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test20

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

# test20.sc has the data to copy in A0:C10, and the columns E to L full of numbers.
# The cursor is in F2. N0:N2 depend on the cells where we paste. H2 is locked.

# print what is different between two sc files: the cells that changed or are new,
# and the ones that were lost. So each test also checks the rest of the sheet.
changes() {
    awk '
        !/^(movetosheet|let|leftstring|rightstring|label|fmt|lock|cellcolor) / { next }
        $1 == "movetosheet" { sheet = $2 == "\"Sheet1\"" ? "" : "Sheet2 "; next }
        {
            gsub(/\{"Sheet1"\}!/, "")
            type = $1 ~ /^(let|leftstring|rightstring|label)$/ ? "" : $1 " "
            key = sheet type $2
            if (NR == FNR) { old[key] = $0; next }
            new[key] = 1
            if (old[key] != $0) print sheet $0
        }
        END { for (key in old) if (! (key in new)) print "lost " key }
    ' $1 $2 | LC_ALL=C sort
}

# run the commands, save, and print what changed
run() {
    rm -f ${NAME}_out.sc
    echo -e "$1\nEXECUTE \"w! ${NAME}_out.sc\"" | eval $VALGRIND_CMD ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload > /dev/null 2>&1
    changes ${NAME}.sc ${NAME}_out.sc
}

# run the commands and print what they output
output() {
    echo -e "$1" | eval $VALGRIND_CMD ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1 | grep -v '^$\|Interp\|Change\|Cells were locked'
}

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

# $1 commands. $2 expected changes in the sheet
test_changes() {
    CMD="$1"
    assert 'run "$CMD"' "$2"
    check_vallog
}

# $1 commands. $2 expected output
test_output() {
    CMD="$1"
    assert 'output "$CMD"' "$2"
    check_vallog
}

yank() { echo "YANKAREA {\"Sheet1\"}!$1 \"${2:-a}\""; }
PASTE='PASTEYANKED {"Sheet1"} 0 "t"'
RANGE="let F2 = 1\nlet F3 = 2\nlet F4 = 3\nlet G2 = 4\nlet G3 = 5\nlet G4 = 6"

if [ "$1" == "keep-vallog" ]; then KEEP=$1; fi

### shapes and positions
# 2 rows x 3 columns -> 3 rows x 2 columns, and nothing else changes
test_changes "$(yank A0:C1)\n$PASTE" "$RANGE"
# a row -> a column
test_changes "$(yank A0:C0)\n$PASTE" "let F2 = 1\nlet F3 = 2\nlet F4 = 3"
# a column -> a row. (H2 is locked, so do it in row 5)
test_changes "$(yank F6:F8)\nGOTO F5\n$PASTE" "let F5 = 1061\nlet G5 = 1071\nlet H5 = 1081"
# only one cell
test_changes "$(yank B1:B1 e)\n$PASTE" "let F2 = 5"
# to the left and above of the yanked range
test_changes "$(yank J6:L7)\nGOTO A0\n$PASTE" "let A0 = 1065\nlet A1 = 1066\nlet A2 = 1067\nlet B0 = 1075\nlet B1 = 1076\nlet B2 = 1077"
# far away, where the sheet has to grow
test_changes "$(yank A0:C1)\nGOTO AZ300\n$PASTE" "let AZ300 = 1\nlet AZ301 = 2\nlet AZ302 = 3\nlet BA300 = 4\nlet BA301 = 5\nlet BA302 = 6"
# over itself
test_changes "$(yank A0:B1)\nGOTO A0\n$PASTE" "let A1 = 2\nlet B0 = 4"
# over a part of itself
test_changes "$(yank A0:C1)\nGOTO B0\n$PASTE" "let B0 = 1\nlet B1 = 2\nlet B2 = 3\nlet C0 = 4\nlet C1 = 5\nlet C2 = 6"
# transposing twice gives the original range
test_changes "$(yank A0:C1)\nGOTO P0\n$PASTE\n$(yank P0:Q2)\nGOTO S0\n$PASTE" "let P0 = 1\nlet P1 = 2\nlet P2 = 3\nlet Q0 = 4\nlet Q1 = 5\nlet Q2 = 6\nlet S0 = 1\nlet S1 = 4\nlet T0 = 2\nlet T1 = 5\nlet U0 = 3\nlet U1 = 6"
# paste the same range two times
test_changes "$(yank A0:C0)\n$PASTE\nGOTO I6\n$PASTE" "let F2 = 1\nlet F3 = 2\nlet F4 = 3\nlet I6 = 1\nlet I7 = 2\nlet I8 = 3"

### empty cells
# the top left cell is empty: the others keep their place. (the command creates the
# cells of both corners, so here A7 is pasted as an empty cell. See also the last tests)
test_changes "$(yank A7:B8)\nGOTO I6\n$PASTE" "let I7 = 72\nlet J6 = 81\nlet J7 = 82\nlost I6"
# as with a normal paste, an empty cell does not delete the one below
test_changes "$(yank A10:C10)\n$PASTE" "let F2 = 101\nlet F4 = 103"

### contents: strings, alignment, formats and formulas
test_changes "$(yank A3:C3)\nGOTO I6\n$PASTE" 'fmt I8 "#,##0.00"\nleftstring I6 = "left"\nlet I8 = 3.5\nrightstring I7 = "right"'
# references are not adjusted, as with a normal paste
test_changes "$(yank A5:C5)\nGOTO I6\n$PASTE" 'leftstring I8 = "n"#"5"\nlet I6 = A0*10\nlet I7 = @sum(A0:C0)'
test_output "$(yank A5:C5)\nGOTO I6\n$PASTE\nGETNUM I6:I7\nGETSTRING I8" "10\n6\nn5"
# the formula that was pasted is recalculated later
test_output "$(yank A5:B5)\nGOTO I6\n$PASTE\nFILL A0:A0 50 0\nGETNUM I6:I7" "500\n55"

### cells that depend on the ones where we paste
test_output "$(yank A0:C1)\n$PASTE\nGETNUM N0:N2" "200\n21\n221"
test_output "$(yank A0:C1)\n$PASTE\nUNDO\nGETNUM N0:N2" "103100\n6189\n109289"
test_output "$(yank A0:C1)\n$PASTE\nUNDO\nREDO\nGETNUM N0:N2" "200\n21\n221"

### undo and redo
test_changes "$(yank A0:C1)\n$PASTE\nUNDO" ""
test_changes "$(yank A0:C1)\n$PASTE\nUNDO\nREDO" "$RANGE"
test_changes "$(yank A0:C1)\n$PASTE\nUNDO\nREDO\nUNDO" ""
test_changes "$(yank A0:C0)\n$PASTE\nGOTO I6\n$PASTE\nUNDO" "let F2 = 1\nlet F3 = 2\nlet F4 = 3"
test_changes "$(yank A0:C1)\nGOTO B0\n$PASTE\nUNDO" ""
test_changes "$(yank A3:C3)\nGOTO I6\n$PASTE\nUNDO" ""
test_changes "$(yank A0:C1)\nGOTO AZ300\n$PASTE\nUNDO" ""

### locked cells
# G4 gets a value only when transposing: nothing has to be pasted
test_changes "LOCK G4\n$(yank A0:C1)\n$PASTE" "lock G4"
# H2 is locked, and it would get a value only without transposing: it does not matter.
# a normal paste does find it
test_changes "$(yank A0:C1)\nPASTEYANKED {\"Sheet1\"} 0 \"a\"" ""

### other sheet
test_changes "$(yank A0:C1)\nMOVETOSHEET \"Sheet2\"\nPASTEYANKED {\"Sheet2\"} 0 \"t\"" "Sheet2 let B1 = 1\nSheet2 let B2 = 2\nSheet2 let B3 = 3\nSheet2 let C1 = 4\nSheet2 let C2 = 5\nSheet2 let C3 = 6"

### rows and columns: they are pasted as a range, without inserting anything
test_changes "$(yank A0:C0 r)\nGOTO P5\n$PASTE" "let P5 = 1\nlet P6 = 2\nlet P7 = 3"
test_changes "$(yank F6:F8 c)\nGOTO P5\n$PASTE" "let P5 = 1061\nlet Q5 = 1071\nlet R5 = 1081"

### it does not fit: there are not so many columns
test_changes "LET P705 = 9\n$(yank P0:P705)\nGOTO R0\n$PASTE" "let P705 = 9"
test_output "LET P705 = 9\n$(yank P0:P705)\nGOTO R0\n$PASTE" "The transposed range does not fit in the sheet. Nothing changed"

### the other ways of pasting stay the same
test_changes "$(yank A0:C1)\nGOTO I6\nPASTEYANKED {\"Sheet1\"} 0 \"a\"" "let I6 = 1\nlet I7 = 4\nlet J6 = 2\nlet J7 = 5\nlet K6 = 3\nlet K7 = 6"
test_changes "$(yank A5:B5)\nGOTO I6\nPASTEYANKED {\"Sheet1\"} 0 \"c\"" "let I6 = I1*10\nlet J6 = @sum(I1:K1)"
test_changes "$(yank A5:B5)\nGOTO I6\nPASTEYANKED {\"Sheet1\"} 0 \"v\"" "let I6 = 10\nlet J6 = 6"

### the real command, with the keyboard: v (select) y (yank) Pt (paste transposed)
# $1 keys to send. python is used just to have a terminal
keys() {
    rm -f ${NAME}_out.sc
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm"
    os.execvp(sys.argv[2], sys.argv[2:])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
out, sent, limit = b"", False, time.time() + 60
while time.time() < limit:
    if not select.select([fd], [], [], 0.1)[0]: continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
    if not sent and b"Sheet1" in out:
        os.write(fd, sys.argv[1].encode())
        sent = True
else: os.kill(pid, 9)' "$1" $(eval echo $VALGRIND_CMD) ../src/sc-im ${NAME}.sc --nodebug
    changes ${NAME}.sc ${NAME}_out.sc
}
# $1 keys. $2 expected changes
test_keys() {
    KEYS="$1"$':w! test20_out.sc\n:q!\n'
    assert 'keys "$KEYS"' "$2"
    check_vallog curses
}
SELECT="gg0vlljy"               # A0:C1
GO="gg0llllljj"                 # F2
test_keys "${SELECT}${GO}Pt" "$RANGE"
test_keys "${SELECT}${GO}Tt" "$RANGE"
test_keys "${SELECT}${GO}Ptu" ""
test_keys "${SELECT}${GO}Ptu"$'\x12' "$RANGE"
# yr: a whole row
test_keys "gg0jjjjjjjjjjjjjjyrkkkkkkkkklllllllllllllllPt" "let P5 = 141\nlet P6 = 142"
# select from B8 to A7, that does not exist, and paste in the first row and column.
# The position of the first cell was wrong, and out of the sheet
test_keys "gg0ljjjjjjjjvhkygg0Pt" "let A1 = 72\nlet B0 = 81\nlet B1 = 82"
# colors
test_keys $'gg0:cellcolor C3 "fg=RED bold=1"\njjjvllygg0lllllllljjjjjjPt' 'cellcolor C3 "fg=RED bold=1"\ncellcolor I8 "fg=RED bold=1"\nfmt I8 "#,##0.00"\nleftstring I6 = "left"\nlet I8 = 3.5\nrightstring I7 = "right"'

rm -f ${NAME}_out.sc
assert_end ${NAME}
