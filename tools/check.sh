#!/bin/zsh
# Sets a sample, compiles the exported .tex with real LaTeX, and says where the two differ.
# tools/check.sh NOTE.md   leaves out/NAME-both-N.png, ours on the left.
set -e
cd ${0:A:h}/..
n=${1:t:r}
.build/press $1 out/$n
(cd out && tectonic $n.tex -o . >/tmp/galley-tec.log 2>&1 || { tail -20 /tmp/galley-tec.log; exit 1 })
mv out/$n.pdf out/$n-latex.pdf
.build/press $1 out/$n >/dev/null
python3 tools/beside.py out/$n.pdf out/$n-latex.pdf
rm -f out/$n-latex-*.png(N) out/$n-both-*.png(N)
pdftoppm -r 143.45 -png out/$n-latex.pdf out/$n-latex
for p in out/$n-latex-*.png(N); do
  i=$((10#${${p:t:r}##*-}))
  [[ -f out/$n-$i.png ]] && ffmpeg -v error -y -i out/$n-$i.png -i $p -filter_complex "[1][0]scale2ref=w=iw:h=ih[b][a];[a][b]hstack" out/$n-both-$i.png
done
