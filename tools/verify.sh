#!/bin/zsh
# Everything that can be checked without a person: the engine, the files, what is let through as a formula, and the app off screen.
# tools/verify.sh --ideas   also asks Apple's model on this Mac for a formula.
cd ${0:A:h}/..
export PATH=$HOME/.blood/bin:$PATH
log=$(mktemp -d)
code=$(sh tools/stamp.sh)
zsh tools/build.sh >$log/build 2>&1 || { tail -20 $log/build; exit 1 }
part() { local n=$1; shift; "$@" >$log/$n 2>&1; echo $? >$log/$n.code }
part engine blood test &
part files zsh -c 'swiftc -Onone -swift-version 5 app/Store.swift tools/filetest/main.swift -o .build/filetest -module-name filetest && .build/filetest' &
part formulas zsh -c 'swiftc -Onone -swift-version 5 app/Writer.swift tools/ideas/main.swift -o .build/ideas -module-name ideas && .build/ideas' &
part backup zsh tools/backuptest.sh &
part app zsh tools/apptest.sh $@ &
wait
bad=0
for n in engine files formulas backup app; do
  if [[ $(<$log/$n.code) == 0 ]]; then echo "ok      $n: $(tail -1 $log/$n)"; else bad=1; echo "FAILED  $n"; rg -i 'fail|not ok|error' $log/$n | head -20; fi
done
# .githooks/pre-push asks whether this very code has passed. Code that changed meanwhile has not.
[[ $bad == 0 && $(sh tools/stamp.sh) == $code ]] && echo $code >.build/verified
exit $bad
