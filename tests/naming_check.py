#!/usr/bin/env python3
"""Naming check: no one-letter names or short forms in our code (see CLAUDE.md, "Clean code").

Every name we give – a local, a parameter, a loop variable, a module table – says what it holds.
Fails on a declared name of one or two letters (but the words in TWO_LETTER_WORDS) or one of
SHORT_FORMS, and prints file:line for each hit. Names of the game or of libraries that we only use
(BeamNG's `v` in vehicle Lua) are fine; `_` stands for a value we skip. Runs in tools/test.sh.

Checked: Lua, JavaScript (also in the UI apps' HTML), Python and shell scripts.

Run: python3 tests/naming_check.py"""
import ast
import bisect
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# two-letter names that are whole words (or the usual name, like id)
TWO_LETTER_WORDS = {"ok", "id", "on", "up", "at", "to", "me", "xp", "ui"}
# short forms of a longer word: write the word
SHORT_FORMS = {
    "msg", "tmp", "err", "veh", "cfg", "cmd", "idx", "cnt", "req", "res", "ext", "dist", "fn", "obj",
    "pos", "dir", "vid", "pid", "rid", "cid", "len", "def", "prev", "opt", "opts", "lic", "fac", "fwd",
    "cam", "val", "num", "str", "arg", "args", "max", "min", "tod", "lo", "hi", "btn", "ref", "src",
    "dst", "dest", "elem", "el", "evt", "ev", "cb", "ctx", "img", "init", "ms", "sec", "secs", "info",
}


def tracked_files():
    out = subprocess.run(["git", "ls-files"], cwd=ROOT, capture_output=True, text=True, check=True).stdout
    return out.splitlines()


def short(name):
    if name == "_":
        return False
    return len(name) == 1 or (len(name) == 2 and name.lower() not in TWO_LETTER_WORDS) or name in SHORT_FORMS


# == Lua =====================================================================

LUA_KEYWORDS = set(
    "and break do else elseif end false for function goto if in local nil not or repeat return "
    "then true until while".split()
)
LUA_TOKEN = re.compile(
    r"--\[(?P<cdepth>=*)\[|--[^\n]*|\[(?P<sdepth>=*)\[|\"(?:\\.|[^\"\\\n])*\"|'(?:\\.|[^'\\\n])*'"
    r"|(?P<name>[A-Za-z_][A-Za-z0-9_]*)|\n|\.\.\.|[^\s]"
)


def lua_tokens(text):
    """(line, word) of every name and punctuation; strings and comments left out."""
    newlines = [index for index, char in enumerate(text) if char == "\n"]
    tokens, position = [], 0
    while position < len(text):
        match = LUA_TOKEN.search(text, position)
        if not match:
            break
        token, end = match.group(0), match.end()
        depth = match.group("cdepth") if match.group("cdepth") is not None else match.group("sdepth")
        if depth is not None:  # long comment or long string
            close = text.find("]" + depth + "]", end)
            end = len(text) if close < 0 else close + len(depth) + 2
        elif token != "\n" and not token.startswith(("--", '"', "'")):
            tokens.append((bisect.bisect_left(newlines, match.start()) + 1, token))
        position = end
    return tokens


def lua_declarations(text):
    """(line, name) of every name the file declares: locals, parameters, loop variables."""
    tokens = lua_tokens(text)
    found = []

    def name_list(index, stop):
        while index < len(tokens):
            line, word = tokens[index]
            if word in stop:
                break
            if re.match(r"[A-Za-z_]\w*$", word) and word not in LUA_KEYWORDS:
                found.append((line, word))
                index += 1
                if index < len(tokens) and tokens[index][1] == "<":  # Lua 5.4 <const>
                    index += 3
                if index < len(tokens) and tokens[index][1] == ",":
                    index += 1
                    continue
            break
        return index

    for index, (line, word) in enumerate(tokens):
        if word == "local":
            if index + 1 < len(tokens) and tokens[index + 1][1] == "function":
                found.append(tokens[index + 2])
            else:
                name_list(index + 1, {"="})
        elif word == "for":
            name_list(index + 1, {"=", "in"})
        elif word == "function":
            cursor = index + 1
            while cursor < len(tokens) and tokens[cursor][1] != "(":
                cursor += 1
            if cursor - 1 > index and tokens[cursor - 1][1] not in ("function", ")"):
                found.append(tokens[cursor - 1])  # the function's own name (also module.name)
            name_list(cursor + 1, {")"})
    return found


# == JavaScript ==============================================================

JS_STRIP = re.compile(r"//[^\n]*|/\*.*?\*/|`(?:\\.|[^`\\])*`|\"(?:\\.|[^\"\\\n])*\"|'(?:\\.|[^'\\\n])*'", re.S)
JS_DECLARATIONS = [
    re.compile(r"\b(?:var|let|const)\s+([^;=]+?)\s*(?:=|;|\bof\b|\bin\b)"),  # names of var/let/const
    re.compile(r"\bfunction\s*[\w$]*\s*\(([^)]*)\)"),  # function parameters
    re.compile(r"\(([^()]*)\)\s*=>"),  # arrow function parameters
    re.compile(r"(?<![\w$.])([A-Za-z_$][\w$]*)\s*=>"),  # one arrow function parameter
    re.compile(r"\bcatch\s*\(\s*([\w$]+)\s*\)"),
]
NG_REPEAT = re.compile(r"ng-repeat\s*=\s*\"\s*\(?\s*([\w$]+)(?:\s*,\s*([\w$]+))?\s*\)?\s+in\b")


def js_declarations(text):
    def blank(match):  # keeps the line count
        return re.sub(r"[^\n]", " ", match.group(0))

    code = JS_STRIP.sub(blank, text)
    found = []
    for pattern in JS_DECLARATIONS:
        for match in pattern.finditer(code):
            line = code.count("\n", 0, match.start()) + 1
            for part in re.split(r"[,{}\[\]\s]+", match.group(1)):
                name = part.split("=")[0].strip().lstrip(".")
                if re.match(r"[A-Za-z_$][\w$]*$", name):
                    found.append((line, name))
    return found


def html_declarations(text):
    found = []
    for script in re.finditer(r"<script[^>]*>(.*?)</script>", text, re.S):
        offset = text.count("\n", 0, script.start(1))
        found += [(line + offset, name) for line, name in js_declarations(script.group(1))]
    for match in NG_REPEAT.finditer(text):
        line = text.count("\n", 0, match.start()) + 1
        found += [(line, name) for name in match.groups() if name]
    return found


# == Python and shell ========================================================


def python_declarations(text):
    found = []
    for node in ast.walk(ast.parse(text)):
        if isinstance(node, ast.Name) and isinstance(node.ctx, ast.Store):
            found.append((node.lineno, node.id))
        elif isinstance(node, ast.arg):
            found.append((node.lineno, node.arg))
        elif isinstance(node, (ast.FunctionDef, ast.ClassDef)):
            found.append((node.lineno, node.name))
        elif isinstance(node, ast.ExceptHandler) and node.name:
            found.append((node.lineno, node.name))
        elif isinstance(node, ast.alias) and node.asname:
            found.append((getattr(node, "lineno", 0), node.asname))
    return found


SHELL_DECLARATIONS = re.compile(r"\bfor\s+(\w+)\s+in\b|\b(?:local|read\s+-r)\s+(\w+)|^\s*(\w+)=", re.M)


def shell_declarations(text):
    found = []
    for match in SHELL_DECLARATIONS.finditer(text):
        line = text.count("\n", 0, match.start()) + 1
        found += [(line, name) for name in match.groups() if name]
    return found


CHECKS = {
    ".lua": lua_declarations,
    ".js": js_declarations,
    ".html": html_declarations,
    ".py": python_declarations,
    ".sh": shell_declarations,
}


def main():
    hits = []
    for path in tracked_files():
        check = CHECKS.get(os.path.splitext(path)[1])
        if not check:
            continue
        with open(os.path.join(ROOT, path), encoding="utf-8") as file:
            text = file.read()
        for line, name in check(text):
            if short(name):
                hits.append(f"{path}:{line}: short name '{name}'")
    if hits:
        print("\n".join(hits))
        print(f"Naming check: {len(hits)} short names – give each a name that says what it holds.")
        sys.exit(1)
    print("Naming check: ok (no short names)")


if __name__ == "__main__":
    main()
