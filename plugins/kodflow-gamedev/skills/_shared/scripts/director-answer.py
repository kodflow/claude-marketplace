#!/usr/bin/env python3
"""Write the constraints and the spec of a director's answer saved to a file.

    python3 -I director-answer.py --answer <file> --constraints <out.json> --spec <out.md>

The file may hold the director/v1 object alone, inside a longer text, or inside
the text blocks of a JSON tool result. `constraints` is copied character for
character, so that no number is rewritten; `spec_markdown` is the string the
answer holds. Nothing is written when either is missing.

Standard library only, Python 3.9 or later.
"""
import argparse
import json
import pathlib
import sys

DECODER = json.JSONDecoder()


def members(text, start):
    """{key: (value, its source text)} of the JSON object that opens at `start`."""
    def skip(i):
        while i < len(text) and text[i] in " \t\r\n":
            i += 1
        return i
    found, i = {}, skip(start + 1)
    while i < len(text) and text[i] == '"':
        key, i = DECODER.raw_decode(text, i)
        i = skip(i)
        if text[i:i + 1] != ":":
            break
        first = skip(i + 1)
        value, i = DECODER.raw_decode(text, first)
        found[key] = (value, text[first:i])
        i = skip(i)
        if text[i:i + 1] != ",":
            break
        i = skip(i + 1)
    return found


def strings(value):
    """Every string inside a decoded JSON value."""
    if isinstance(value, str):
        yield value
    elif isinstance(value, (list, dict)):
        for v in value.values() if isinstance(value, dict) else value:
            yield from strings(v)


def answer_of(text, depth=0):
    """The members of the first director/v1 object with both outputs, or None."""
    at = text.find("{")
    while at >= 0:
        try:
            doc, end = DECODER.raw_decode(text, at)
        except ValueError:
            at = text.find("{", at + 1)
            continue
        if isinstance(doc.get("constraints"), dict) and isinstance(doc.get("spec_markdown"), str):
            return members(text, at)
        at = text.find("{", end)
    if depth < 2:                        # the answer as a string of a tool result
        try:
            outer = json.loads(text)
        except ValueError:
            return None
        for s in strings(outer):
            found = answer_of(s, depth + 1)
            if found:
                return found
    return None


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--answer", required=True)
    ap.add_argument("--constraints", required=True)
    ap.add_argument("--spec", required=True)
    a = ap.parse_args(argv)
    try:
        found = answer_of(pathlib.Path(a.answer).read_text(encoding="utf-8"))
        if not found:
            print(f"director-answer: {a.answer}: no object with constraints and spec_markdown", file=sys.stderr)
            return 1
        for path, data in ((a.constraints, found["constraints"][1] + "\n"), (a.spec, found["spec_markdown"][0])):
            pathlib.Path(path).write_bytes(data.encode("utf-8"))
    except (OSError, ValueError) as e:
        print(f"director-answer: {e}", file=sys.stderr)
        return 1
    print(f"wrote {a.constraints} and {a.spec}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
