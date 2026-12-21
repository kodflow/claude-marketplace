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
PIECE = re.compile(QUOTED.pattern + r"""|[^'"\\]+""", re.S)
VARIABLE = re.compile(r"\$\{?(\w+)")
# Claude Code replaces these itself, anywhere in a command and in its `args`
PLACEHOLDER = re.compile(r"\$\{(CLAUDE_(?:PROJECT_DIR|PLUGIN_ROOT|PLUGIN_DATA)|user_config\.[^}]*)\}")
OPENING = {"if", "then", "elif", "else", "while", "until", "do", "!", "{", "time"}
CLOSING = {"fi", "done", "}"}
WRAPPERS = {"exec", "command", "builtin", "env", "nohup"}
SETTING = {"unset", "read", "mapfile", "readarray", "getopts", "let", "printf"}     # each can set the names it is given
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


class Word(str):
    """A word of a shell line, its quotes removed. `pieces`: each piece of it with
    how it was quoted, "'" for no expansion at all, '"' for variables only, "" for all."""

    def __new__(cls, pieces):
        word = super().__new__(cls, "".join(text for text, _ in pieces))
        word.pieces = pieces
        return word


class Line:
    """What the commands already read on a line have changed for the next ones."""

    def __init__(self):
        self.moved, self.names = False, set()


def word_of(text):
    """The Word that a shell reads in a piece of its line."""
    pieces = []
    for piece in PIECE.findall(text):
        if piece[0] == '"':
            for part in re.findall(r"\\.|[^\\]+", piece[1:-1], re.S):
                pieces.append((part[1], "'") if part[0] == "\\" and part[1] in '$"\\`' else (part, '"'))
        elif piece[0] in "'\\":
            pieces.append((piece[1:-1] if piece[0] == "'" else piece[1:], "'"))
        else:
            pieces.append((piece, ""))
    return Word(pieces)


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
            words.append(word_of(QUOTED.sub(joined, token["word"])))
            # quoted: an argument that looks like an operator
            unread = unread or bool(words[-1]) and set(words[-1]) <= set("|&;()<>\n")
    return [*filter(None, [*out, words])], unread


def substituted(text):
    """A text with the path placeholders of Claude Code replaced. One of unknown value is not followed."""
    def value(m):
        if not os.environ.get(m[1]):
            raise Unread
        return os.environ[m[1]]
    return PLACEHOLDER.sub(value, text)


def expand(word, line):
    """What a program receives for a word. One given in `args` is no Word: no shell expands it."""
    if not isinstance(word, Word):
        return substituted(word)
    out = []
    for at, (text, quote) in enumerate(word.pieces):
        text = substituted(text)
        if quote != "'":
            names = set(VARIABLE.findall(text))
            if quote == "" and at == 0 and text[0] == "~":
                if "/" not in text and len(word.pieces) > 1:        # a quote inside the name of the home
                    raise Unread
                names.add("HOME")
                text = os.path.expanduser(text)
            blanks = len(text.split())
            text = os.path.expandvars(text)
            # Unknown, changed earlier on the line, or cut in several words by its blanks
            if "$" in text or names & line.names or quote == "" and len(text.split()) != blanks:
                raise Unread
        out.append(text)
    return "".join(out)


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


def is_wrapper(word, line):
    """Whether a word runs the program that follows it. A path must name a file that runs."""
    if "/" in word:
        return os.path.basename(word) in PROGRAMS and program_fault(expand(word, line), line) is None
    return word in WRAPPERS


def unwrapped(words, line):
    """A simple command from its program on: no opening word, assignment or wrapper."""
    while words and (words[0] in OPENING or ASSIGNMENT.match(words[0])
                     or len(words) > 1 and is_wrapper(words[0], line)):
        if PATH_SET.match(words[0]):
            raise Lost
        if words[0] == "command" and words[1] in ("-v", "-V"):
            return []
        words = words[1:]
    return words


def program_fault(program, line):
    """What is wrong with a program, or None."""
    if "/" in program:
        if line.moved and not os.path.isabs(program):
            raise Unread
        if not os.path.isfile(program):
            return f"MISSING {program}"
        if not os.access(program, os.X_OK):
            return f"NOT-EXECUTABLE {program}"
    elif program not in BUILTINS and not shutil.which(program):
        return f"MISSING {program}"
    return None


def fault(words, line):
    """What is wrong with one unwrapped command, or None."""
    if not words or words[0] in CLOSING:
        return None
    if words[0] in NOT_FOLLOWED or words[0] in DECLARING and any(map(PATH_SET.match, words)) \
            or words[0] in SETTING and "PATH" in words:
        raise Lost
    if words[0].startswith("-"):                            # the option of a wrapper
        raise Unread
    program = expand(words[0], line)
    if wrong := program_fault(program, line):
        return wrong
    name = os.path.basename(program)
    if name in INTERPRETERS and (script := script_of(name, words[1:])) is not None:
        script = expand(script, line)
        if line.moved and not os.path.isabs(script):
            raise Unread
        if not os.path.isfile(script):
            return f"MISSING {script}"
    return None


def names_set(words, own):
    """The names that a command changes for the rest of its line. `own`: the command, unwrapped."""
    if not own:
        return {ASSIGNMENT.match(w)[0].rstrip("+=") for w in words if ASSIGNMENT.match(w)}
    if own[0] in DECLARING:
        return {ASSIGNMENT.match(w)[0].rstrip("+=") for w in own[1:] if ASSIGNMENT.match(w)}
    return {w.split("=")[0] for w in own[1:]} if own[0] in SETTING else set()


def judge_line(commands, unread=False):
    """The faults of a line, and whether a part of it was not followed."""
    faults, line = [], Line()
    for whole in commands:
        words = whole
        try:
            words = unwrapped(words, line)
            faults.append(fault(words, line))
        except Lost:
            return faults, True
        except Unread:
            unread = True
        # After the option of a wrapper the program may be any word
        line.moved = line.moved or not MOVING.isdisjoint(words if words and words[0].startswith("-") else words[:1])
        line.names |= names_set(whole, words)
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
