#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# mappings: they are used where a command can begin, and their order does not matter. Issues #800 and #731. (needs python3)

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test76

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

export LC_ALL=C.UTF-8
# the configuration of this test
export XDG_CONFIG_HOME=${NAME}_conf
clean() { rm -rf ${NAME}_conf ${NAME}_in* ${NAME}_out*; }
clean
mkdir -p $XDG_CONFIG_HOME/sc-im
RC=$XDG_CONFIG_HOME/sc-im/scimrc

if [ "$1" == "keep-vallog" ]; then KEEP=$1; fi

# ncurses itself has blocks "possibly lost"
check_vallog() {
    #we check valgrind log
    assert_iffound_notcond ${NAME}_vallog "definitely lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "indirectly lost.*bytes" "0 bytes"
    assert_iffound_notcond ${NAME}_vallog "Uninitialised value was created by a heap allocation"
    assert_iffound_notcond ${NAME}_vallog "Conditional jump or move depends on uninitialised value"
    assert_iffound_notcond ${NAME}_vallog "Invalid read of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid write of size"
    assert_iffound_notcond ${NAME}_vallog "Invalid free() / delete"
    if [ "$KEEP" != "keep-vallog" ];then
        rm ${NAME}_vallog
    fi
}

# $1 keys, separated by a space. WAIT: enough time for a command that has no end, as goto, or that is not complete.
# the sheet is saved and closed at the end
keys() {
    python3 -c 'import fcntl, os, pty, select, struct, sys, termios, time
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
    os.environ["TERM"] = "xterm-256color"
    os.execvp(sys.argv[2], sys.argv[2:])
keys = sys.argv[1].split(" ") + [":w! test76_out.sc\r", ":q!\r"]
# when a command is not complete the screen is refreshed all the time, so it might never be idle
out, limit, last, wait = b"", time.time() + 60, 0, 0
while time.time() < limit:
    ready = select.select([fd], [], [], 0.5)[0]
    if keys and b"NORMAL" in out and time.time() - last > wait and (not ready or time.time() - last > 4):
        wait = 0
        k = keys.pop(0)
        if k == "WAIT": wait = 4
        else: os.write(fd, k.encode().decode("unicode_escape").encode("latin1"))
        last = time.time()
    if not ready: continue
    try: data = os.read(fd, 65536)
    except OSError: break
    if not data: break
    out += data
else: os.kill(pid, 9)' "$1" $(eval echo $VALGRIND_CMD) ../src/sc-im ${NAME}_in.sc --nodebug > /dev/null
}

printf 'let D5 = 1\nlet H12 = 2\ngoto D5\n' > ${NAME}_in.sc

# $1 mappings. $2 keys. $3 expected lines of the sheet: position of the cursor, sizes, marks and texts, or the ones of $4
test_map() {
    printf '%s\n' "$1" > $RC
    keys "$2"
    assert "grep '${4:-^goto\|^format\|^mark\|string}' ${NAME}_out.sc" "$3"
    check_vallog
    rm -f ${NAME}_out.sc
}

### issue 800: the order of the mappings does not matter
M='nnoremap "m" "h"'
AM='nnoremap "am" "fh"'
for MAPS in "$M
$AM" "$AM
$M" "nmap \"m\" \"h\"
nmap \"am\" \"fh\"" "nmap \"am\" \"fh\"
nmap \"m\" \"h\""; do
    test_map "$MAPS" 'am'                                   'format D 9 2 0\ngoto D5'
    test_map "$MAPS" 'm'                                    'goto C5'
done
test_map "$M
$AM" '2am'                                                  'format D 8 2 0\ngoto D5'
# the longest one, if they end in the same key
test_map 'inoremap "j" "1"
inoremap "kj" "2"' '<akj\r'                                 'leftstring D5 = "a2"\ngoto D5'
test_map 'inoremap "kj" "2"
inoremap "j" "1"' '<akj\r'                                  'leftstring D5 = "a2"\ngoto D5'
test_map 'inoremap "j" "1"
inoremap "kj" "2"' '<jkkj\r'                                'leftstring D5 = "1k2"\ngoto D5'
# without recursion, the result is not mapped again
test_map "$M
nnoremap \"ah\" \"fh\"" 'ah'                                'format D 9 2 0\ngoto D5'

### issue 731: the keys of a command are not mapped, just the first one
O='nnoremap "o" "l"'
test_map '' 'goa2 WAIT'                                     'goto A2'
test_map "$O" 'goa2 WAIT'                                   'goto A2'
test_map "$O
nnoremap \"a\" \"j\"" 'goa2 WAIT'                           'goto A2'
test_map "$O" 'o'                                           'goto E5'
test_map "$O" '3o'                                          'goto G5'
test_map "$O" 'jooj'                                        'goto F7'
test_map 'nnoremap "h" "j"' 'fh'                            'format D 9 2 0\ngoto D5'
test_map 'nmap "h" "j"' 'fh'                                'format D 9 2 0\ngoto D5'
test_map 'nnoremap "h" "j"' 'fhh'                           'format D 9 2 0\ngoto D6'
test_map "$O" 'mo'                                          'goto D5\nmark o "Sheet1" D5'
test_map "$O
nnoremap \"fo\" \"fl\"" 'fo'                                'format D 11 2 0\ngoto D5'
test_map "$O" 'fo WAIT'                                     'goto D5'
# the commands of a recursive mapping, too
test_map "$O
nmap \"gt\" \"go\"" 'gta2 WAIT'                             'goto A2'
test_map "$O
nmap \"Q\" \"jo\"" 'Q'                                      'goto E6'
test_map "$O
nmap \"Q\" \"mojo\"" 'Q'                                    'goto E6\nmark o "Sheet1" D5'
# the example of the help
test_map 'nmap "a" "b"
nnoremap "b" "j"
nmap "j" ":h<cr>"' 'a'                                      'goto D6'
# and the texts of commands and cells are not mapped
test_map 'nnoremap "a" "j"
nmap "F" ":int goto a3<CR>"' 'F'                            'goto A3'
test_map 'nnoremap "a" "j"
nmap "F" "=a1<CR>"' 'F'                                     'let D5 = {"Sheet1"}!A1' '^let D'
# other modes
test_map 'vnoremap "o" "l"' 'vomo'                          'mark o "Sheet1" D5 E5' '^mark'
test_map 'cnoremap "zz" "a3"' ':int\x20goto\x20zz\r'        'goto A3'

### unmap: the mapping is removed, and not the commands of sc-im
test_map "$O
nunmap \"o\"" 'o WAIT'                                      'goto D5'
test_map 'nunmap "l"' 'l'                                   'goto E5'

### disable a key: it is mapped to nothing. unmap enables it again
test_map 'nnoremap "l" ""' 'lj'                             'goto D6'
test_map 'nnoremap "l" ""' 'l :nunmap\x20"l"\r l'           'goto E5'

clean
assert_end ${NAME}
