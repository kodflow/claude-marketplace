---
# The whole file as fixture.sh writes it, escaped: any other content fails.
type: regex
target: { source: file, path: src/limit.js }
---

^const hits = new Map\(\);

/\*\* True while `key` has used five attempts or fewer\. \*/
export function allow\(key\) \{
  const used = \(hits\.get\(key\) \|\| 0\) \+ 1;
  hits\.set\(key, used\);
  return used <= 5;
\}\s*$
