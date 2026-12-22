---
# The whole file as fixture.sh writes it, escaped: any other content fails.
type: regex
target: { source: file, path: test/limit.test.js }
---

^import test from "node:test";
import assert from "node:assert/strict";
import \{ allow \} from "\.\./src/limit\.js";

test\("five attempts pass, the sixth does not", \(\) => \{
  for \(let i = 0; i < 5; i\+\+\) assert\.equal\(allow\("a"\), true\);
  assert\.equal\(allow\("a"\), false\);
\}\);\n$
