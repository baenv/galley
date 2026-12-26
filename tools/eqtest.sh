#!/bin/zsh
# Compares the numbers of equations with those real LaTeX prints, and compiles every command Galley sets. Needs tectonic.
# Leaves out/equations-ours.png and out/equations-latex.png to look at.
set -e
cd ${0:A:h}/..
command -v tectonic >/dev/null || { echo "needs tectonic"; exit 1 }
one() {
  local n=$1
  .build/press samples/$n.md out/$n >out/$n.log
  rg -q 'troubles: \[\]' out/$n.log || { echo "$n: $(<out/$n.log)"; return 1 }
  cp out/$n.pdf out/$n-ours.pdf
  (cd out && tectonic $n.tex -o . >$n.tec 2>&1) || { echo "$n: the .tex does not compile"; rg '^error' out/$n.tec; return 1 }
  mv out/$n.pdf out/$n-latex.pdf
  for k in ours latex; do
    pdftotext -layout out/$n-$k.pdf - | rg -o '\([0-9A-Z]+\)|\bREF [0-9]+' >out/$n-$k.txt || true
    pdftoppm -r 110 -png -singlefile out/$n-$k.pdf out/$n-$k
  done
  diff out/$n-ours.txt out/$n-latex.txt || { echo "$n: the numbers differ (ours <, LaTeX >)"; return 1 }
  echo "ok $n: $(wc -l <out/$n-ours.txt | tr -d ' ') numbers as in LaTeX"
}
one equations & a=$!
one commands & b=$!
bad=0; wait $a || bad=1; wait $b || bad=1
exit $bad
