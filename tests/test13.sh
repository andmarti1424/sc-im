#!/usr/bin/env bash
## SEE https://github.com/lehmannro/assert.sh for usage
# a save must not destroy an existing file, and must tell when it fails

#Exit immediately if a command exits with a non-zero status.
set -e

NAME=test13

VALGRIND_CMD='valgrind -v --log-file=${NAME}_vallog --tool=memcheck --track-origins=yes --leak-check=full --show-leak-kinds=all --show-reachable=no'
. assert.sh

DIR=${NAME}_dir.v2
rm -rf $DIR
mkdir $DIR

# ':w name' without '!' must not overwrite name.sc
echo 'let A0 = 1' > $DIR/other.sc
CMD='EXECUTE "w test13_dir.v2/other"'
assert "echo -e '${CMD}' | $VALGRIND_CMD ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1 |grep -v '^$\|Interp'" 'File already exists. Use "!" to force rewrite.'
assert "cat $DIR/other.sc" "let A0 = 1"

#we check valgrind log
assert_iffound_notcond ${NAME}_vallog "definitely lost.*bytes" "0 bytes"
assert_iffound_notcond ${NAME}_vallog "indirectly lost.*bytes" "0 bytes"
assert_iffound_notcond ${NAME}_vallog "possibly lost.*bytes" "0 bytes"
assert_iffound_notcond ${NAME}_vallog "Uninitialised value was created by a heap allocation"
assert_iffound_notcond ${NAME}_vallog "Conditional jump or move depends on uninitialised value"
assert_iffound_notcond ${NAME}_vallog "Invalid read of size"
assert_iffound_notcond ${NAME}_vallog "Invalid write of size"
assert_iffound_notcond ${NAME}_vallog "Invalid free() / delete"
if [ "$1" != "keep-vallog" ];then
    rm ${NAME}_vallog
fi

# a dot in the directory is not an extension: .sc has to be added
CMD='EXECUTE "w test13_dir.v2/new"'
assert "echo -e '${CMD}' | $VALGRIND_CMD ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1 |grep 'written'" 'File "test13_dir.v2/new.sc" written'
assert "ls $DIR" "new.sc\nother.sc"

#we check valgrind log
assert_iffound_notcond ${NAME}_vallog "definitely lost.*bytes" "0 bytes"
assert_iffound_notcond ${NAME}_vallog "indirectly lost.*bytes" "0 bytes"
assert_iffound_notcond ${NAME}_vallog "possibly lost.*bytes" "0 bytes"
assert_iffound_notcond ${NAME}_vallog "Uninitialised value was created by a heap allocation"
assert_iffound_notcond ${NAME}_vallog "Conditional jump or move depends on uninitialised value"
assert_iffound_notcond ${NAME}_vallog "Invalid read of size"
assert_iffound_notcond ${NAME}_vallog "Invalid write of size"
assert_iffound_notcond ${NAME}_vallog "Invalid free() / delete"
if [ "$1" != "keep-vallog" ];then
    rm ${NAME}_vallog
fi

# permissions and symbolic links are kept
cp ${NAME}.sc $DIR/real.sc
chmod 640 $DIR/real.sc
ln -s real.sc $DIR/link.sc
CMD='LET B0 = 77\nEXECUTE "w! test13_dir.v2/link.sc"'
assert "echo -e '${CMD}' | ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1 |grep -c 'written'" "1"
assert "grep '^let B0' $DIR/real.sc" "let B0 = 77"
assert "ls -l $DIR/real.sc |cut -c1-10" "-rw-r-----"
assert_raises "test -L $DIR/link.sc" 0

# the process gets killed in the middle of a save (SIGXFSZ, file size limit).
# the previous version has to remain as it was. No valgrind: its log is limited too.
cp ${NAME}.sc $DIR/big.sc
CMD='EXECUTE "w! test13_dir.v2/big.sc"'
assert "echo -e '${CMD}' | (ulimit -c 0; ulimit -f 1; ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1) |grep -c 'written'" "0"
assert_raises "cmp ${NAME}.sc $DIR/big.sc" 0
rm -f $DIR/big.sc.*

# the write fails, as with a full disk: tell it, keep the file, leave no temporary files
assert "echo -e '${CMD}' | (trap '' XFSZ; ulimit -f 1; ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1) |grep -c 'written'" "0"
assert "echo -e '${CMD}' | (trap '' XFSZ; ulimit -f 1; ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1) |grep -c 'could not be saved'" "1"
assert_raises "cmp ${NAME}.sc $DIR/big.sc" 0
assert "ls $DIR |grep -c 'big.sc.'" "0"

# a csv that cannot be written: the document still has unsaved changes
CMD='LET B0 = 9\nEXECUTE "w test13_dir.v2/none/a.csv"\nEXECUTE "load test13.sc"'
assert "echo -e '${CMD}' | $VALGRIND_CMD ../src/sc-im ${NAME}.sc --nocurses --nodebug --quit_afterload 2>&1 |grep -c 'Changes were made since last save'" "1"

#we check valgrind log
assert_iffound_notcond ${NAME}_vallog "definitely lost.*bytes" "0 bytes"
assert_iffound_notcond ${NAME}_vallog "indirectly lost.*bytes" "0 bytes"
assert_iffound_notcond ${NAME}_vallog "possibly lost.*bytes" "0 bytes"
assert_iffound_notcond ${NAME}_vallog "Uninitialised value was created by a heap allocation"
assert_iffound_notcond ${NAME}_vallog "Conditional jump or move depends on uninitialised value"
assert_iffound_notcond ${NAME}_vallog "Invalid read of size"
assert_iffound_notcond ${NAME}_vallog "Invalid write of size"
assert_iffound_notcond ${NAME}_vallog "Invalid free() / delete"
if [ "$1" != "keep-vallog" ];then
    rm ${NAME}_vallog
fi

rm -rf ${NAME}_dir.v2
assert_end ${NAME}
