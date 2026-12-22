---
# The whole file as fixture.sh writes it, escaped: any other content fails.
type: regex
target: { source: file, path: src/login.js }
---

^import \{ allow \} from "\./limit\.js";

export function login\(request, users\) \{
  const \{ name, password \} = request\.body;
  if \(!allow\(request\.ip\)\) return \{ status: 429 \};
  console\.log\(`login \$\{name\} \$\{password\}`\);
  const user = users\.get\(name\);
  return user && user\.password === password \? \{ status: 200 \} : \{ status: 401 \};
\}\s*$
