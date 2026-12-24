#!/bin/zsh
# Compares samples with real LaTeX, row by row, and prints the rows that are off by 0.3 pt or more.
cd ${0:A:h}/..
[[ $# -eq 0 ]] && set -- samples/*.md
for f in $@; do
  n=${f:t:r}
  { tools/check.sh $f > out/$n.words 2>&1; pages=$(pdfinfo out/$n.pdf | awk '/^Pages/{print $2}')
    for p in {1..$pages}; do python3 tools/rows.py out/$n.pdf out/$n-latex.pdf $p; done > out/$n.rows } &
done
wait
for f in $@; do n=${f:t:r}; echo "$n: $(rg -c '\|.*\|.*[+-]\d' out/$n.rows) rows, off: $(rg -c '[+-](0\.[3-9]|[1-9])' out/$n.rows || echo 0)"; rg "[+-](0\.[3-9]|[1-9])" out/$n.rows | head -${ROWS:-12}; done
