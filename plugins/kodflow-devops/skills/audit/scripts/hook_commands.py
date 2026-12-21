#!/usr/bin/env python3
"""hook_commands.py [settings.json]: the hook commands that point at nothing.

Prints one line per fault, then a count. MISSING and NOT-EXECUTABLE name the
program, or the script an interpreter is given. NOT-CHECKED names a command
this reader does not follow (a loop, inline code, an unknown variable), or an
event it cannot read: a person reads it, it is not counted as a fault. Runs nothing. Exits 0.
"""
import json, os, re, shlex, shutil, sys

ASSIGNMENT = re.compile(r"[A-Za-z_]\w*\+?=")
PATH_SET = re.compile(r"PATH\+?=")
# A `#` opens a comment only where a word could start. A substitution or an
# open quote matches nothing, and the reading stops there.
TOKEN = re.compile(r"""[^\S\n]+ | \#[^\n]*
    | (?P<redirection>(?:\d*|&)[<>]+[&|]?) | (?P<separator>[;&|()\n]+)
    | (?P<word>(?: [^\s"'\\;&|()<>`$] | \$(?!\() | \\. | '[^']*' | "(?:[^"\\`$] | \$(?!\() | \\.)*" )+)""", re.X | re.S)
OPENING = {"if", "then", "elif", "else", "while", "until", "do", "!", "{", "time"}
CLOSING = {"fi", "done", "}"}
WRAPPERS = {"exec", "command", "env", "nohup"}
BUILTINS = {".", ":", "alias", "bg", "break", "builtin", "cd", "command", "continue", "echo", "eval", "exec", "exit",
            "export", "false", "hash", "popd", "printf", "pushd", "pwd", "read", "return", "set", "shift", "shopt",
            "source", "test", "[", "trap", "true", "type", "ulimit", "umask", "unalias", "unset", "wait"}
NOT_FOLLOWED = {"for", "case", "select", "function", "[["}
SHELLS = {"bash", "sh", "zsh", "dash", ".", "source"}
INTERPRETERS = SHELLS | {"node", "python", "python3"}
# The options that carry the program itself, and those that take a value. Those
# of a shell are letters in any order: script_of reads them one by one.
INLINE = {"node": re.compile(r"-(?:e|p|pe)$|--(?:eval|print)(?:=|$)"), "python": re.compile(r"-[bBdEiIOPqRsSuvx]*[cm]")}
VALUED = {"--rcfile", "--init-file", "-r", "--require", "--import", "-W", "-X"}


class Unread(Exception):
    """One command is not followed."""


class Lost(Unread):
    """Nor is anything after it on the line."""


def simple_commands(command):
    """The words of each simple command of a shell line, then None where the reading stops."""
    command = command.replace("\\\n", "")
    words, skip, out, at = [], False, [], 0
    while at < len(command):
        token = TOKEN.match(command, at)
        if not token or "<<" in (token["redirection"] or ""):
            return [*filter(None, out), None]
        at = token.end()
        if token["redirection"]:                            # its target is no word
            skip = True
        elif token["separator"]:
            # After a word, a parenthesis is a function, an array or a pattern
            if token["separator"][0] == "(" and words and words[-1] not in OPENING:
                return [*filter(None, out), None]
            out.append(words)
            words, skip = [], False
        elif token["word"] and skip:
            skip = False
        elif token["word"]:
            word = shlex.split(token["word"])[0]
            if word and set(word) <= set("|&;()<>\n"):      # quoted: an argument that looks like an operator
                return [*filter(None, out), None]
            words.append(word)
    return [*filter(None, [*out, words])]


def expand(word):
    word = os.path.expanduser(os.path.expandvars(word))
    if "$" in word:
        raise Unread
    return word


def script_of(program, args):
    """The file an interpreter is told to run, or None."""
    args = iter(args)
    for arg in args:
        if program in SHELLS and re.fullmatch(r"[-+][A-Za-z]+", arg):
            if "c" in arg:
                raise Unread
            if "s" in arg:                                  # the program is read from the input
                return None
            for _ in re.findall("[oO]", arg):
                next(args, None)
        elif arg == "-":
            return None
        elif program not in SHELLS and INLINE[program.rstrip("3")].match(arg):
            raise Unread
        elif arg in VALUED:
            next(args, None)
        elif not arg.startswith(("-", "+")):
            return arg
    return None


def fault(words, moved):
    """What is wrong with one simple command, or None. `moved`: a `cd` came before it."""
    while words and (words[0] in OPENING or ASSIGNMENT.match(words[0]) or words[0] in WRAPPERS and len(words) > 1):
        if PATH_SET.match(words[0]):
            raise Lost
        if words[0] == "command" and words[1] in ("-v", "-V"):
            return None
        words = words[1:]
    if not words or words[0] in CLOSING:
        return None
    if words[0] in NOT_FOLLOWED or words[0] == "export" and any(map(PATH_SET.match, words)):
        raise Lost
    if words[0].startswith("-"):                            # the option of a wrapper
        raise Unread
    program = expand(words[0])
    if "/" in program:
        if moved and not os.path.isabs(program):
            raise Unread
        if not os.path.isfile(program):
            return f"MISSING {program}"
        if not os.access(program, os.X_OK):
            return f"NOT-EXECUTABLE {program}"
    elif program not in BUILTINS and not shutil.which(program):
        return f"MISSING {program}"
    name = os.path.basename(program)
    if name in INTERPRETERS and (script := script_of(name, words[1:])) is not None:
        script = expand(script)
        if moved and not os.path.isabs(script):
            raise Unread
        if not os.path.isfile(script):
            return f"MISSING {script}"
    return None


def judge(commands):
    """The faults of a line, and whether a part of it was not followed."""
    faults, unread, moved = [], False, False
    for words in commands:
        try:
            if words is None:
                raise Lost
            faults.append(fault(words, moved))
        except Lost:
            return faults, True
        except Unread:
            unread = True
        moved = moved or not {"cd", "pushd", "popd"}.isdisjoint(words)
    return faults, unread


def entries_of(event, groups, malformed):
    """The command hooks of one event. What has another shape goes to `malformed`."""
    def listed(value, what):
        if value is None or isinstance(value, list):
            return value or []
        malformed[f"NOT-CHECKED {event}: {what} is not a list"] = None
        return []

    for matcher in listed(groups, "its value"):
        if not isinstance(matcher, dict):
            malformed[f"NOT-CHECKED {event}: a matcher is not an object"] = None
            continue
        for entry in listed(matcher.get("hooks"), "`hooks`"):
            if isinstance(entry, dict) and "command" not in entry and entry.get("type") != "command":
                continue
            args = entry.get("args", []) if isinstance(entry, dict) else None
            if isinstance(args, list) and all(isinstance(a, str) for a in [entry.get("command"), *args]):
                yield entry
            else:
                malformed[f"NOT-CHECKED {event}: a hook is malformed"] = None


def main(settings):
    os.environ.setdefault("CLAUDE_PROJECT_DIR", os.getcwd())
    try:
        with open(settings, encoding="utf-8") as f:
            hooks = json.load(f).get("hooks")
        events = ({} if hooks is None else hooks).items()
    except (OSError, ValueError, AttributeError) as err:
        print(f"NOT-CHECKED {settings}: {err}")
        return 0
    faults, unread = {}, {}
    entries = [entry for event, groups in events for entry in entries_of(event, groups, unread)]
    for entry in entries:
        command = entry["command"]
        # With `args`, the command is a program and no shell reads it
        found, partly = judge([[command, *entry["args"]]] if "args" in entry else simple_commands(command))
        faults.update(dict.fromkeys(filter(None, found)))
        if partly:
            unread[f"NOT-CHECKED {command}"] = None
    print("\n".join([*faults, *unread, f"{len(entries)} hook command(s), {len(faults)} fault(s), "
                                       f"{len(unread)} not checked"]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else
                  os.path.join(os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude"), "settings.json")))
