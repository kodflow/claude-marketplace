#!/usr/bin/env python3
"""hook_commands.py [settings.json]: the hook commands that point at nothing.

Prints one line per fault, then a count. MISSING and NOT-EXECUTABLE name the
program, or the script an interpreter is given. NOT-CHECKED names a command
this reader does not follow (a loop, a substitution, an unknown variable): it
is to be read by a person, not counted as a fault. Runs nothing. Exits 0.
"""
import json, os, re, shlex, shutil, sys

ASSIGNMENT = re.compile(r"[A-Za-z_]\w*\+?=")
SEPARATORS = set("|&;()\n")
OPENING = {"if", "then", "elif", "else", "while", "until", "do", "!", "{", "time"}
CLOSING = {"fi", "done", "}"}
WRAPPERS = {"exec", "command", "env", "nohup"}
BUILTINS = {".", ":", "alias", "bg", "break", "builtin", "cd", "continue", "echo", "eval", "exit", "export", "false",
            "hash", "printf", "pwd", "read", "return", "set", "shift", "shopt", "source", "test", "[", "trap", "true",
            "type", "ulimit", "umask", "unalias", "unset", "wait"}
NOT_FOLLOWED = {"for", "case", "select", "function", "[["}
INTERPRETERS = {"bash", "sh", "zsh", "dash", "node", "python", "python3"}
# Options that carry the program itself, and options that take a value
INLINE = {"-e", "-m", "-p", "--eval", "--print", "-"}
VALUED = {"-o", "-O", "+o", "+O", "--rcfile", "--init-file", "-r", "--require", "--import", "-W", "-X"}


class Unread(Exception):
    pass


def simple_commands(command):
    """The words of each simple command of a shell line."""
    if re.search(r"\$\(|`|<<", command):
        raise Unread
    lexer = shlex.shlex(command, posix=True, punctuation_chars="();<>|&\n")
    lexer.whitespace, lexer.whitespace_split, lexer.commenters = " \t\r", True, ""
    words, skip, out = [], False, []
    try:
        for token in lexer:
            if token and set(token) <= SEPARATORS:
                out.append(words)
                words = []
            elif token and set(token) <= set("<>&|"):       # a redirection: its target is no word
                if words and words[-1].isdigit():
                    words.pop()
                skip = True
            elif skip:
                skip = False
            else:
                words.append(token)
    except ValueError:
        raise Unread from None
    return [w for w in [*out, words] if w]


def expand(word):
    word = os.path.expanduser(os.path.expandvars(word))
    if "$" in word:
        raise Unread
    return word


def script_of(program, args):
    """The file an interpreter is told to run, or None."""
    args = iter(args)
    for arg in args:
        if arg in INLINE or program not in ("node", "python", "python3") and re.fullmatch(r"-[a-z]*c", arg) \
                or program.startswith("python") and arg == "-c":
            return None
        if arg in VALUED:
            next(args, None)
        elif not arg.startswith(("-", "+")):
            return arg
    return None


def fault(words):
    """What is wrong with one simple command, or None."""
    while words and (words[0] in OPENING or ASSIGNMENT.match(words[0])
                     or words[0] in WRAPPERS and len(words) > 1 and not words[1].startswith("-")):
        words = words[1:]
    if not words or words[0] in CLOSING or words[0].startswith("#"):
        return None
    if words[0] in NOT_FOLLOWED:
        raise Unread
    program = expand(words[0])
    if "/" in program:
        if not os.path.isfile(program):
            return f"MISSING {program}"
        if not os.access(program, os.X_OK):
            return f"NOT-EXECUTABLE {program}"
    elif program not in BUILTINS and not shutil.which(program):
        return f"MISSING {program}"
    name = os.path.basename(program)
    if name in INTERPRETERS or name in (".", "source"):
        script = script_of(name, words[1:])
        if script is not None and not os.path.isfile(script := expand(script)):
            return f"MISSING {script}"
    return None


def main(settings):
    os.environ.setdefault("CLAUDE_PROJECT_DIR", os.getcwd())
    try:
        with open(settings, encoding="utf-8") as f:
            groups = (json.load(f).get("hooks") or {}).values()
    except (OSError, ValueError, AttributeError) as err:
        print(f"NOT-CHECKED {settings}: {err}")
        return 0
    entries = [h for group in groups for matcher in group or [] for h in matcher.get("hooks") or [] if h.get("command")]
    faults, unread = {}, {}
    for entry in entries:
        command = entry["command"]
        try:
            # With `args`, the command is a program and no shell reads it
            lines = [[command, *entry["args"]]] if "args" in entry else simple_commands(command)
            faults.update(dict.fromkeys(filter(None, map(fault, lines))))
        except Unread:
            unread[f"NOT-CHECKED {command}"] = None
    print("\n".join([*faults, *unread, f"{len(entries)} hook command(s), {len(faults)} fault(s), "
                                       f"{len(unread)} not checked"]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else
                  os.path.join(os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude"), "settings.json")))
