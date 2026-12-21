#!/usr/bin/env python3
"""hook_commands.py [settings.json]: the hook commands that point at nothing.

Prints one line per fault, then a count. MISSING and NOT-EXECUTABLE name the
program, or the script an interpreter is given. NOT-CHECKED names a command
this reader does not follow (a loop, inline code, an unknown variable), or an
event it cannot read: a person reads it, it is not counted as a fault.
Runs nothing. Exits 0.
"""
import json, os, re, shlex, shutil, sys

ASSIGNMENT = re.compile(r"[A-Za-z_]\w*\+?=")
PATH_SET = re.compile(r"PATH\+?=")
# A `#` opens a comment only where a word could start. A backslash at the end
# of a line joins the next one: a blank between two words, nothing inside one. A
# substitution or an open quote matches nothing, and the reading stops there.
TOKEN = re.compile(r"""(?:[^\S\n]|\\\n)+ | \#[^\n]*
    | (?P<redirection>(?:\d*|&)[<>]+[&|]?) | (?P<separator>[;&|()\n]+)
    | (?P<word>(?: [^\s"'\\;&|()<>`$] | \$(?!\() | \\. | '[^']*' | "(?:[^"\\`$] | \$(?!\() | \\.)*" )+)""", re.X | re.S)
QUOTED = re.compile(r"""'[^']*'|"(?:[^"\\]|\\.)*"|\\.""", re.S)
OPENING = {"if", "then", "elif", "else", "while", "until", "do", "!", "{", "time"}
CLOSING = {"fi", "done", "}"}
WRAPPERS = {"exec", "command", "builtin", "env", "nohup"}
PROGRAMS = {"env", "nohup"}                                 # the wrappers that a path can name
DECLARING = {"export", "declare", "typeset", "readonly", "local"}
MOVING = {"cd", "pushd", "popd"}
BUILTINS = DECLARING | MOVING | {
    ".", ":", "[", "alias", "bg", "break", "builtin", "command", "continue", "dirs", "disown", "echo", "eval", "exec",
    "exit", "false", "fg", "getopts", "hash", "jobs", "let", "mapfile", "printf", "pwd", "read", "readarray", "return",
    "set", "shift", "shopt", "source", "test", "times", "trap", "true", "type", "ulimit", "umask", "unalias", "unset",
    "wait"}
NOT_FOLLOWED = {"for", "case", "select", "function", "[["}
SHELLS = {"bash", "sh", "zsh", "dash", ".", "source"}
INTERPRETERS = SHELLS | {"node", "python", "python3"}
# The options that carry the program itself, and those that take a value. Those
# of a shell are letters in any order: script_of reads them one by one.
INLINE = {"node": re.compile(r"-(?:e|p|pe)$|--(?:eval|print)(?:=|$)"), "python": re.compile(r"-[bBdEiIOPqRsSuvx]*[cm]")}
# The hooks that run no command
OTHER_TYPES = ("prompt", "agent", "http", "mcp_tool")
VALUED = {"--rcfile", "--init-file", "-r", "--require", "--import", "-W", "-X"}


class Unread(Exception):
    """One command is not followed."""


class Lost(Unread):
    """Nor is anything after it on the line."""


def joined(quoted):
    """A piece of a word without the ends of line that a backslash hides."""
    text = quoted[0]
    return text if text[0] == "'" else re.sub(r"\\(.)", lambda m: "" if m[1] == "\n" else m[0], text, flags=re.S)


def simple_commands(command):
    """The words of each simple command of a shell line, and whether a part of it was not followed."""
    words, skip, out, at, unread = [], False, [], 0, False
    while at < len(command):
        token = TOKEN.match(command, at)
        if not token or "<<" in (token["redirection"] or ""):
            return [*filter(None, out)], True
        at = token.end()
        if token["redirection"]:                            # its target is no word
            skip = True
        elif token["separator"]:
            # After a word, a parenthesis is a function, an array or a pattern
            if token["separator"][0] == "(" and words and words[-1] not in OPENING:
                return [*filter(None, out)], True
            out.append(words)
            words, skip = [], False
        elif token["word"] and skip:
            skip = False
        elif token["word"]:
            words.append(shlex.split(QUOTED.sub(joined, token["word"]))[0])
            # quoted: an argument that looks like an operator
            unread = unread or bool(words[-1]) and set(words[-1]) <= set("|&;()<>\n")
    return [*filter(None, [*out, words])], unread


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


def is_wrapper(word, moved):
    """Whether a word runs the program that follows it. A path must name a file that runs."""
    if "/" in word:
        return os.path.basename(word) in PROGRAMS and program_fault(expand(word), moved) is None
    return word in WRAPPERS


def unwrapped(words, moved):
    """A simple command from its program on: no opening word, assignment or wrapper."""
    while words and (words[0] in OPENING or ASSIGNMENT.match(words[0])
                     or len(words) > 1 and is_wrapper(words[0], moved)):
        if PATH_SET.match(words[0]):
            raise Lost
        if words[0] == "command" and words[1] in ("-v", "-V"):
            return []
        words = words[1:]
    return words


def program_fault(program, moved):
    """What is wrong with a program, or None. `moved`: a `cd` came before it."""
    if "/" in program:
        if moved and not os.path.isabs(program):
            raise Unread
        if not os.path.isfile(program):
            return f"MISSING {program}"
        if not os.access(program, os.X_OK):
            return f"NOT-EXECUTABLE {program}"
    elif program not in BUILTINS and not shutil.which(program):
        return f"MISSING {program}"
    return None


def fault(words, moved):
    """What is wrong with one unwrapped command, or None."""
    if not words or words[0] in CLOSING:
        return None
    if words[0] in NOT_FOLLOWED or words[0] in DECLARING and any(map(PATH_SET.match, words)):
        raise Lost
    if words[0].startswith("-"):                            # the option of a wrapper
        raise Unread
    program = expand(words[0])
    if wrong := program_fault(program, moved):
        return wrong
    name = os.path.basename(program)
    if name in INTERPRETERS and (script := script_of(name, words[1:])) is not None:
        script = expand(script)
        if moved and not os.path.isabs(script):
            raise Unread
        if not os.path.isfile(script):
            return f"MISSING {script}"
    return None


def judge_line(commands, unread=False):
    """The faults of a line, and whether a part of it was not followed."""
    faults, moved = [], False
    for words in commands:
        try:
            words = unwrapped(words, moved)
            faults.append(fault(words, moved))
        except Lost:
            return faults, True
        except Unread:
            unread = True
        # After the option of a wrapper the program may be any word
        moved = moved or not MOVING.isdisjoint(words if words and words[0].startswith("-") else words[:1])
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
        if matcher.get("hooks") is None:
            malformed[f"NOT-CHECKED {event}: a matcher has no `hooks`"] = None
        for entry in listed(matcher.get("hooks"), "`hooks`"):
            if isinstance(entry, dict) and entry.get("type") in OTHER_TYPES:
                continue
            args = entry.get("args", []) if isinstance(entry, dict) else None
            if isinstance(args, list) and all(isinstance(a, str) for a in [entry.get("command"), *args]):
                yield entry
            else:
                malformed[f"NOT-CHECKED {event}: a hook is malformed"] = None


def entries_in(hooks):
    """(entries, malformed): the command hooks of a `hooks` object, and a note for what has another shape."""
    malformed = {}
    events = {} if hooks is None else hooks
    entries = [entry for event, groups in events.items() for entry in entries_of(event, groups, malformed)]
    return entries, list(malformed)


def hook_entries(settings):
    """(entries, malformed) of a settings.json or hooks.json. Raises OSError or ValueError."""
    with open(settings, encoding="utf-8") as f:
        return entries_in(json.load(f).get("hooks"))


def judge(entries):
    """(faults, unread): what is wrong with each command, and the commands this reader does not follow."""
    faults, unread = {}, {}
    for entry in entries:
        command = entry["command"]
        # With `args`, the command is a program and no shell reads it
        if "args" in entry:
            line = [command, *entry["args"]]
            found, partly = judge_line([line])
            command = shlex.join(line)
        else:
            found, partly = judge_line(*simple_commands(command))
        faults.update(dict.fromkeys(filter(None, found)))
        if partly:
            unread[command] = None
    return list(faults), list(unread)


def main(settings):
    os.environ.setdefault("CLAUDE_PROJECT_DIR", os.getcwd())
    try:
        entries, malformed = hook_entries(settings)
    except (OSError, ValueError, AttributeError) as err:
        print(f"NOT-CHECKED {settings}: {err}")
        return 0
    faults, unread = judge(entries)
    print("\n".join([*faults, *malformed, *(f"NOT-CHECKED {c}" for c in unread),
                     f"{len(entries)} hook command(s), {len(faults)} fault(s), "
                     f"{len(malformed) + len(unread)} not checked"]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else
                  os.path.join(os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude"), "settings.json")))
