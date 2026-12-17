#!/usr/bin/env python3
# =============================================
#   archenemy - tests/lib/ci_workflow_paths.py
#   Ścieżki repo w krokach `run:` workflowu CI istnieją względem katalogu,
#   w którym krok naprawdę stoi (F1, 2026-12-17: joby klonują repo do
#   podkatalogu `src` przez `git init -q src`, a krok budowania wołał
#   `make -C src/flux-wall` — czyli ./src/flux-wall zamiast ./src/src/flux-wall).
#
#   Dla każdego joba:
#     - katalog klonu = `git init -q <dir>` z kroku, który porównuje
#       `rev-parse HEAD` z "$SHA" (brak = ✗: bez niego nie wiadomo, od czego
#       liczyć ścieżki);
#     - katalog kroku: workspace, albo klon przy `working-directory: <klon>`
#       i od linii `cd <klon>` w `run:`; inny `working-directory`/`cd` = ✗/koniec
#       sprawdzania względnych ścieżek w tym kroku;
#     - w workspace sprawdzane są słowa `<klon>/…` i `./<klon>/…` (bez
#       przedrostka klonu muszą istnieć w repo); w klonie każde względne słowo
#       z „/” musi istnieć w repo;
#     - pętle `for v in a b c; do` są rozwijane, słowa z innym `$` pomijane;
#     - artefakt budowania (`…/build/…` pod istniejącym katalogiem) wolno.
#   Kroki „Build flux-wall…”: bez `continue-on-error` i `if:` w kroku, z `make -C`
#   i adnotacją `::error`; `continue-on-error` joba tylko dla rawhide.
#   To nie jest parser YAML: zna wcięcia tego workflowu (jobs → steps → klucze).
#   Wyjście: linie „OK …” / „BAD …”; kod 0 = brak BAD i co najmniej jedno OK.
#   Uruchom: python3 tests/lib/ci_workflow_paths.py <workflow.yml> <repo>
#   Tryb pomocniczy: --run <job> <nazwa kroku> <workflow.yml> — wypisuje blok
#   `run:` kroku bez wcięcia (pakiet wykonuje go na atrapie make).
# =============================================
import os
import re
import sys
import textwrap

TOKEN = re.compile(r"(?<![\w$/.:{}@-])(?:\./)?[A-Za-z_][\w.-]*(?:/(?:[\w.-]|\$\{?\w+\}?)+)+")
FOR_LOOP = re.compile(r"\bfor\s+(\w+)\s+in\s+([^;]+);\s*do\b")
RAWHIDE_ONLY = "${{ matrix.release == 'rawhide' }}"


def indent(line):
    return len(line) - len(line.lstrip(" "))


def parse_jobs(lines):
    """jobs → [(job_id, job_keys, [step])], step = {klucz: wartość, 'run': tekst}."""
    jobs = []
    i = 0
    while i < len(lines) and lines[i].rstrip() != "jobs:":
        i += 1
    i += 1
    job = None
    steps_indent = None
    step = None
    while i < len(lines):
        line = lines[i]
        text = line.strip()
        if not text or text.startswith("#"):
            i += 1
            continue
        ind = indent(line)
        if ind == 0:
            break
        m = re.match(r"^  ([\w-]+):\s*$", line)
        if m:
            job = {"id": m.group(1), "keys": {}, "steps": []}
            jobs.append(job)
            steps_indent = None
            step = None
            i += 1
            continue
        if job is None:
            i += 1
            continue
        if ind == 4:
            k, _, v = text.partition(":")
            job["keys"][k] = v.strip()
            steps_indent = None
            if k == "steps":
                steps_indent = -1
            i += 1
            continue
        if steps_indent is not None and text.startswith("- "):
            if steps_indent == -1:
                steps_indent = ind
            if ind == steps_indent:
                step = {}
                job["steps"].append(step)
                text = text[2:]
                ind += 2
        if step is None or steps_indent in (None, -1):
            i += 1
            continue
        key_indent = steps_indent + 2
        if ind == key_indent:
            k, _, v = text.partition(":")
            v = v.strip()
            if v in ("|", ">", "|-", ">-"):
                block = []
                i += 1
                while i < len(lines) and (not lines[i].strip() or indent(lines[i]) > key_indent):
                    block.append(lines[i])
                    i += 1
                step[k] = "\n".join(block)
                continue
            step[k] = v
        i += 1
    return jobs


def clone_dir(job):
    for st in job["steps"]:
        run = st.get("run", "")
        if '"$SHA"' in run and "rev-parse HEAD" in run:
            m = re.search(r"git init -q (\S+)", run)
            if m:
                return m.group(1)
    return None


def path_ok(repo, rel):
    rel = rel[2:] if rel.startswith("./") else rel
    if os.path.lexists(os.path.join(repo, rel)):
        return True
    parts = rel.split("/")
    if "build" in parts:
        base = "/".join(parts[: parts.index("build")])
        return bool(base) and os.path.isdir(os.path.join(repo, base))
    return False


def expand(token, loops):
    out = [token]
    for var, values in loops.items():
        nxt = []
        for t in out:
            if "$" + var in t or "${" + var + "}" in t:
                nxt += [t.replace("${" + var + "}", v).replace("$" + var, v) for v in values]
            else:
                nxt.append(t)
        out = nxt
    return out


def check_step(job_id, st, clone, repo, report):
    name = st.get("name", "?")
    where = "%s / %s" % (job_id, name)
    run = st.get("run")
    if run is None:
        return
    wd = st.get("working-directory")
    in_clone = False
    if wd is not None:
        if wd.strip("'\"").rstrip("/") in (clone, "./" + clone):
            in_clone = True
        else:
            report(False, "%s: working-directory %s to nie klon %s — nie wiem, od czego liczyć ścieżki" % (where, wd, clone))
            return
    loops = {}
    for m in FOR_LOOP.finditer(run):
        loops[m.group(1)] = [v for v in m.group(2).split() if "$" not in v]
    lost = False
    for line in run.split("\n"):
        code = line.strip()
        if not code or code.startswith("#"):
            continue
        m = re.match(r"^cd\s+(\S+)", code)
        if m:
            target = m.group(1).strip("'\"").rstrip("/")
            if target in (clone, "./" + clone) and not in_clone:
                in_clone = True
            else:
                lost = True
            continue
        if lost:
            continue
        for raw in TOKEN.findall(code):
            for tok in expand(raw, loops):
                if "$" in tok:
                    continue
                bare = tok[2:] if tok.startswith("./") else tok
                if in_clone:
                    rel = bare
                elif bare.startswith(clone + "/"):
                    rel = bare[len(clone) + 1:]
                else:
                    continue
                ok = path_ok(repo, rel)
                ctx = "klon %s" % clone if in_clone else "workspace, klon w ./%s" % clone
                if ok:
                    report(True, "%s: %s → %s (%s)" % (where, tok, rel, ctx))
                else:
                    report(False, "%s: %s → brak %s w repo (%s)" % (where, tok, rel, ctx))


def check_build_step(job, st, report):
    where = "%s / %s" % (job["id"], st.get("name", "?"))
    run = st.get("run", "")
    report("continue-on-error" not in st, "%s: krok bez continue-on-error" % where)
    report("if" not in st, "%s: krok bez warunku if:" % where)
    report("make -C" in run, "%s: krok woła make -C" % where)
    report("::error" in run, "%s: krok zgłasza adnotację ::error" % where)
    coe = job["keys"].get("continue-on-error")
    report(coe in (None, RAWHIDE_ONLY), "%s: continue-on-error joba tylko dla rawhide (jest: %s)" % (where, coe))


def main(workflow, repo):
    with open(workflow, encoding="utf-8") as f:
        lines = f.read().split("\n")
    results = []

    def report(ok, msg):
        results.append(ok)
        print(("OK " if ok else "BAD ") + msg)

    jobs = parse_jobs(lines)
    if not jobs:
        report(False, "nie znaleziono żadnego joba w %s" % workflow)
    builds = 0
    for job in jobs:
        clone = clone_dir(job)
        if clone is None:
            report(False, "%s: brak kroku klonu (git init -q <dir> + rev-parse HEAD = $SHA)" % job["id"])
            continue
        for st in job["steps"]:
            check_step(job["id"], st, clone, repo, report)
            if st.get("name", "").startswith("Build flux-wall"):
                builds += 1
                check_build_step(job, st, report)
    if not builds:
        report(False, "brak kroku „Build flux-wall…” w żadnym jobie")
    return 0 if results and all(results) else 1


def print_run(job_id, step_name, workflow):
    with open(workflow, encoding="utf-8") as f:
        jobs = parse_jobs(f.read().split("\n"))
    for job in jobs:
        for st in job["steps"]:
            if job["id"] == job_id and st.get("name") == step_name and "run" in st:
                print(textwrap.dedent(st["run"]))
                return 0
    print("brak kroku %s / %s" % (job_id, step_name), file=sys.stderr)
    return 1


if __name__ == "__main__":
    if len(sys.argv) == 5 and sys.argv[1] == "--run":
        sys.exit(print_run(sys.argv[2], sys.argv[3], sys.argv[4]))
    if len(sys.argv) != 3:
        print("użycie: ci_workflow_paths.py <workflow.yml> <repo>", file=sys.stderr)
        sys.exit(2)
    sys.exit(main(sys.argv[1], sys.argv[2]))
