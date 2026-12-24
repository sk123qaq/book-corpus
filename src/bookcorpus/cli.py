"""book-corpus 命令行。子命令都是对 scripts/ 下脚本的分发，行为与直接跑脚本一致。"""

import ast
import json
import os
import pkgutil
import runpy
import sqlite3
import subprocess
import sys
from pathlib import Path

from . import __version__, docenv, envfile, pdfenv, preflight, rerankenv, workspace

# 不在这里 import lib_common：它 import 时就按 cwd 定根，先 import 会让
# run_script 设的 BOOKS_ROOT 失效。只算路径，脚本自己 import。
SCRIPTS_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "scripts")

#: 跑之前就要有模型配置的脚本；宁可先报缺，也不要跑到一半再失败。
MODEL_SCRIPTS = frozenset({"ingest", "classify_books", "classify_model", "daily", "split_md_batch", "ops_pdf_triage"})

ALIASES = {
    "ingest": "ingest",
    "library": "build_library",
    "catalog": "gen_book_catalog",
    "render": "build_index",
    "index": "build_para_index",
    "embed": "embed_corpus",
    "search": "qsearch",
    "query": "book_query",
    "eval": "eval_retrieval",
    "eval-ab": "eval_embed_ab",
    "verify": "verify_phase",
    "status": "ops_status",
    "numbers": "doc_numbers",
    "stats": "corpus_stats",
    "daily": "daily",
    "normalize": "normalize_md",
    "normalize-batch": "normalize_corpus_batch",
}

HELP = """book-corpus <命令> [参数...]

工作区
  init <目录> [--force] [--no-pdf-venv] [--set-default] [--no-env]
                          建一个空工作区；顺手建 工作区/.venv-pdf/.venv-docs 并装依赖，
                          仅当 .env 未设或已指同根时写 BOOKS_ROOT（可用 --set-default 覆盖、--no-env 跳过）
  sample                  装内置样书《阿Q正传》，空库马上能检索
  doctor [--json]         体检工作区
  venv [--check]          建/补 工作区/.venv-pdf 与 工作区/.venv-docs；--check 只导入一遍依赖
  model [set|setup-pi|check]
                          看/改这个工作区用哪个 pi 模型、思考等级、端点和 key
  daily [--date D] [--book UID] [--chapter N] [--dry-run] [--force]
                          写一期日课到 日课/YYYY-MM-DD.json；install-timer 装定时器
  list                    列出脚本与别名
  serve [--root <目录>] [--port P] [--eager]
                          起单进程桌面后台网关（/_desktop/* 控制面 + 按需托管 5 个服务）

检索
  embed [--status|--verify|--dry-run] [--books B0001,B0002] [--force] [--serve]
                          把 md 正文切块做 embedding；产物在 build/检索/embeddings/，
                          断点续跑，--serve 只前台起 llama-server
  eval-ab [--uids B0001,B0002] [--sample-size 8] [--work-dir DIR]
                          隔离样本 A/B 对比：上下文前缀、L0 规范化与水章/注释过滤评测
  rerank-setup [--check|--probe|--force] [--json]
                          先检 GPU/显存并测速源，达标才建 工作区/.venv-rerank 与下模型
  rerank-serve [--serve|--daemon|--status] [--url URL]
                          启停或探活交叉编码器精排 HTTP 服务（默认 18081 端口）

文档
  docs check [--data-root <目录>] [--since <rev>]
                          对账：facts 生成块、状态头、旧路径、相对链接、端口；
                          给了 --data-root 再比 AGENTS「现状」数字。不一致退出 1
  docs write              重写 docs/reference/facts.md 与 docs/INDEX.md

跑脚本
  run <脚本> [参数...]    scripts/ 下任一脚本，例如 run scan_library --help
  <别名> [参数...]        常用脚本的短名，见 list

全局 --root <目录> 可以出现在任意位置。不传时依次看 BOOKS_ROOT、当前目录上层的 books.toml。"""


def script_path(name):
    if name.endswith(".py"):
        name = name[:-3]
    path = os.path.join(SCRIPTS_DIR, name + ".py")
    if not os.path.exists(path):
        raise SystemExit("没有这个脚本：%s（book-corpus list 看全部）" % name)
    return path


def run_script(name, argv, root):
    path = script_path(name)
    if os.path.splitext(os.path.basename(path))[0] in MODEL_SCRIPTS:
        preflight.require(["books.model"], root)
    os.environ["BOOKS_ROOT"] = root
    if SCRIPTS_DIR not in sys.path:
        sys.path.insert(0, SCRIPTS_DIR)
    sys.argv = [path, *list(argv)]
    runpy.run_path(path, run_name="__main__")


def split_root(argv):
    """把任意位置的 --root X / --root=X 摘出来，其余原样返回。"""
    root, rest = None, []
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg == "--root" and i + 1 < len(argv):
            root = argv[i + 1]
            i += 2
            continue
        if arg.startswith("--root="):
            root = arg.split("=", 1)[1]
            i += 1
            continue
        rest.append(arg)
        i += 1
    return root, rest


def _init_build(root):
    """新库也要有 library.db 与 index.db：没书时 search/query 返回 0 条，不是报错。"""
    made = []
    if not os.path.exists(os.path.join(root, "build", "library.db")):
        made.append(("书目库", _run_here(root, "library", quiet=True)))
    if not os.path.exists(os.path.join(root, "build", "检索", "index.db")):
        made.append(("检索索引", _run_here(root, "index", "--rebuild", quiet=True)))
    for label, ok in made:
        if not ok:
            print("%s 没建好，跑 book-corpus %s 重试" % (label, "library" if label == "书目库" else "index --rebuild"))
        else:
            print("%s：空库已建好" % label)
    return all(ok for _label, ok in made)


def _record_init_env(path, set_default=False, no_env=False):
    if no_env:
        print("已跳过写入 .env（--no-env）")
        return
    env_dest = envfile.writable_target()
    existing = (envfile.read(env_dest).get("BOOKS_ROOT") or "").strip() if env_dest.is_file() else ""
    same_root = bool(existing) and Path(existing).expanduser().resolve() == Path(path).expanduser().resolve()
    if set_default or not existing or same_root:
        env_path = envfile.set_value("BOOKS_ROOT", path)
        print("已记 BOOKS_ROOT=%s 到 %s" % (path, env_path))
        return
    print(
        "保留既有 BOOKS_ROOT=%s（在 %s）；如需切换默认工作区请加 --set-default，或用 --root %s"
        % (existing, env_dest, path)
    )


def cmd_init(target, force, pdf_venv, set_default=False, no_env=False):
    path = workspace.init(target, __version__, force, pdf_venv)
    print("工作区建好：%s" % path)
    # 建完把根记进 .env：已有不同 BOOKS_ROOT 时默认不覆盖，避免临时 init 改掉生产配置。
    # shell 里 export 的 BOOKS_ROOT 仍然优先（envfile.load 只补没设过的键）。
    _record_init_env(path, set_default=set_default, no_env=no_env)
    for label, mod, retry in (
        ("PDF 环境", pdfenv, "book-corpus venv --root %s" % path),
        ("docs 环境", docenv, "book-corpus venv --root %s" % path),
    ):
        ok, detail = mod.versions(path)
        if ok:
            print("%s：%s" % (label, detail))
        else:
            print("%s没建好：%s" % (label, detail))
            print("  重试：%s" % retry)
    _init_build(path)
    print("下一步：放一本书进 %s/books/_收件箱，或跑 book-corpus sample 用内置样书" % path)
    return 0


def _index_books(root):
    path = os.path.join(root, "build", "检索", "index.db")
    if not os.path.exists(path):
        return None
    con = sqlite3.connect("file:%s?mode=ro" % path, uri=True)
    try:
        row = con.execute("select value from meta where key='books'").fetchone()
    finally:
        con.close()
    try:
        return int(row[0]) if row else 0
    except (TypeError, ValueError):
        return 0


MODEL_SET_FLAGS = ("provider", "model", "thinking", "base_url", "api_key_env", "api")


def _model_set(root, rest):
    from . import pimodel

    changes, i = {}, 0
    while i < len(rest):
        arg = rest[i]
        if arg.startswith("--") and i + 1 < len(rest):
            field = arg[2:].replace("-", "_")
            if field not in MODEL_SET_FLAGS:
                raise SystemExit(
                    "model set 不认 %s；能改：%s" % (arg, " ".join("--" + f.replace("_", "-") for f in MODEL_SET_FLAGS))
                )
            changes[field] = rest[i + 1]
            i += 2
            continue
        if arg == "--clear":
            changes.update(dict.fromkeys(MODEL_SET_FLAGS, ""))
            i += 1
            continue
        raise SystemExit("model set 看不懂 %s；用法：book-corpus model set --model <id> [--thinking high]" % arg)
    if not changes:
        raise SystemExit("model set 要至少改一项：book-corpus model set --model <id>")
    if changes.get("thinking") and changes["thinking"] not in pimodel.LEVELS:
        raise SystemExit("--thinking 只认 %s" % "、".join(pimodel.LEVELS))
    table = pimodel.save(root, changes)
    cfg = pimodel.load(root)
    print("写进 books.toml [model]：%s" % json.dumps(table, ensure_ascii=False))
    print("实际调用：%s" % " ".join(pimodel.model_flags(cfg["values"]) or ["（用 pi 自己的默认）"]))
    if cfg["values"]["base_url"]:
        print("配了 base_url，要把它交给 pi：book-corpus model setup-pi")
    print("验一次：book-corpus model check")
    return 0


def _model_show(root):
    from . import pimodel

    cfg = pimodel.load(root)
    values, sources = cfg["values"], cfg["sources"]
    for field in pimodel.FIELDS:
        print("  %-12s %-38s %s" % (field, values[field] or "（空）", sources[field]))
    flags = pimodel.model_flags(values)
    print("  实际调用      pi %s" % (" ".join(flags) if flags else "（用 pi 自己的默认模型）"))
    model_ref = cfg["ref"]
    known = pimodel.known_models()
    if not known:
        print("  pi 模型表      读不到（pi 不在 PATH？），跳过核对")
    elif model_ref and any(model_ref in line or model_ref.split("/", 1)[-1] in line for line in known):
        print("  pi 模型表      有 %s" % model_ref)
    elif model_ref:
        print(
            "  pi 模型表      没找到 %s —— 先 /model 看看 pi 里有什么，或 book-corpus model set --model <id>"
            % model_ref
        )
    print("")
    print("在 pi 里选（最省事）：/login 选 provider 并给 key，/model 选模型，/thinking 选思考等级；")
    print("                     把选中的写进项目：book-corpus model set --provider <p> --model <id> --thinking <级>")
    print("自己搭的 OpenAI 兼容端点：book-corpus model set --provider <名> --model <id> \\")
    print("                         --base-url https://.../v1 --api-key-env <存 key 的环境变量>")
    print("                        book-corpus model setup-pi   把这套端点写进 ~/.pi/agent/models.json")
    print("验一次：book-corpus model check（真发一句，看回不回 ok）")
    return 0


def _model_check(root):
    from . import pimodel

    cfg = pimodel.load(root)
    result = pimodel.run(cfg["values"], "只回复两个字：ok", timeout=120)
    cmd = " ".join(result.get("argv") or [f"direct:{result.get('api', 'openai-completions')}"])
    key = cfg["values"]["api_key_env"]
    if key and os.environ.get(key):
        cmd = cmd.replace(os.environ[key], "****")
    print("跑：%s" % cmd)
    if result["ok"]:
        print("回：%s（%d ms）" % (result["text"][:200], result["ms"]))
        return 0
    print("失败：%s（%d ms）" % (result["error"], result["ms"]))
    print("先按提示在 pi 里把 provider/key/模型配好，再回来 check。")
    return 1


def _model_setup_pi(root):
    from . import pimodel

    cfg = pimodel.load(root)
    changed, detail = pimodel.setup_pi(cfg["values"])
    print(detail)
    if changed:
        print("pi 下次启动/打开 /model 时读到新端点；之后 book-corpus model check 验一次。")
    return 0


def cmd_model(root, rest):
    action = rest[0] if rest else "show"
    if action in ("show", "--json"):
        return _model_show(root)
    if action == "set":
        return _model_set(root, rest[1:])
    if action == "setup-pi":
        return _model_setup_pi(root)
    if action == "check":
        return _model_check(root)
    raise SystemExit("model 只认 show、set、setup-pi、check")


def _run_here(root, *argv, quiet=False):
    """子进程跑本包：run_script 同进程跑会复用已 import 的 lib_common，根是旧值。"""
    env = dict(os.environ, BOOKS_ROOT=root)
    proc = subprocess.run([sys.executable, "-m", "bookcorpus", *argv], capture_output=True, text=True, env=env)
    if quiet and proc.returncode == 0:
        return True
    out = (proc.stdout or "").rstrip()
    if out:
        print(out)
    if proc.returncode != 0:
        err = (proc.stderr or "").rstrip()
        print(err or "命令失败：book-corpus %s" % " ".join(argv))
    return proc.returncode == 0


def cmd_sample(root):
    from . import sample

    if not os.path.isfile(os.path.join(root, "books.toml")):
        raise SystemExit("不是工作区：%s 里没有 books.toml。先 book-corpus init <目录>" % root)
    have = sample.load_books(root)
    if have:
        uid, doc = have[0]
        chapters, chars = sample._count(root, uid)
        print("样书已在库：%s《%s》%d 章 %d 字" % (uid, doc.get("title") or sample.TITLE, chapters, chars))
    else:
        uid, chapters, chars = sample.install(root)
        print(
            "样书入库：%s《%s》%d 章 %d 字（%s）"
            % (uid, sample.TITLE, chapters, chars, sample.SUBJECTS[0] + "/" + sample.SUBJECTS[1])
        )
    _run_here(root, "library")
    books = _index_books(root)
    if books is None or books <= 1:
        _run_here(root, "index", "--rebuild")
    else:
        print("索引里已有 %d 本书，没动它。要把样书加进检索：book-corpus index --rebuild" % books)
    print("试一条：book-corpus search 你那里配姓赵")
    print("问书：book-corpus query 阿Q为什么挨打")
    return 0


def cmd_venv(root, check):
    """PDF 与 docs 两个环境一起建/查；任一坏掉就返回 1。"""
    bad = 0
    for label, mod in (("PDF 环境", pdfenv), ("docs 环境", docenv)):
        if check:
            ok, detail = mod.versions(root)
        else:
            ok, detail = mod.create(root)
            if ok:
                ok, detail = mod.versions(root)
        print(("%s：%s" % (label, detail)) if ok else ("%s不可用：%s" % (label, detail)))
        if not ok:
            bad += 1
    return 1 if bad else 0


def cmd_doctor(root, as_json):
    rows = workspace.check(root, __version__)
    config = []
    for status in preflight.check_all(root):
        level = "ok" if status.state == preflight.OK else "warn"
        detail = status.detail
        if status.missing:
            detail += "；" + " ".join(part.strip() for part in status.fix.splitlines())
        config.append((level, "配置·" + status.label, detail))
    if as_json:
        all_rows = rows + config
        payload = [{"level": lv, "label": lb, "detail": d} for lv, lb, d in all_rows]
        print(json.dumps(payload, ensure_ascii=False, indent=2))
    else:
        for level, label, detail in rows:
            print("%-5s %-*s %s" % (level, max(len(lb) for _lv, lb, _d in rows), label, detail))
        if config:
            print("")
            for level, label, detail in config:
                print("%-5s %-*s %s" % (level, max(len(lb) for _lv, lb, _d in config), label, detail))
    return 1 if any(lv == "fail" for lv, _lb, _d in rows) else 0


def cmd_remap(root, rest):
    from . import remap
    from .scripts import layout as LY

    db = os.path.join(LY.Layout(workspace.resolve(root)).index_dir, "index.db")
    old_db = None
    mapping = None
    i = 0
    while i < len(rest):
        arg = rest[i]
        if arg == "--db" and i + 1 < len(rest):
            db = rest[i + 1]
            i += 2
            continue
        if arg == "--old-db" and i + 1 < len(rest):
            old_db = rest[i + 1]
            i += 2
            continue
        if arg == "--map" and i + 1 < len(rest):
            mapping = rest[i + 1]
            i += 2
            continue
        i += 1
    if not mapping:
        raise SystemExit("remap 要 --map <对照表.csv>")
    code, lines = remap.run(db, mapping, old_db, "--apply" in rest)
    for line in lines:
        print(line)
    return code


def cmd_docs(rest):
    from . import docfacts

    action = rest[0] if rest and rest[0] in ("check", "write") else "check"
    args = rest[1:] if rest and rest[0] in ("check", "write") else rest
    repo = docfacts.REPO_ROOT
    data_root = None
    since = None
    while args:
        flag = args.pop(0)
        if flag == "--repo":
            repo = args.pop(0)
        elif flag == "--data-root":
            data_root = args.pop(0)
        elif flag == "--since":
            since = args.pop(0)
        elif flag in ("-h", "--help"):
            print("book-corpus docs check|write [--repo DIR] [--data-root DIR] [--since REV]")
            return 0
        else:
            print("不认识的参数：%s" % flag)
            return 2
    if action == "write":
        for rel in docfacts.write(repo=repo):
            print("写了 %s" % rel)
        return 0
    if action == "check":
        return docfacts.run_check(repo=repo, data_root=data_root, since=since)
    print("docs 只认 check 或 write")
    return 2


def cmd_migrate(root, rest):
    from . import migrate

    dest = None
    mode = None
    out = "."
    i = 0
    while i < len(rest):
        arg = rest[i]
        if arg == "--dest" and i + 1 < len(rest):
            dest = rest[i + 1]
            i += 2
            continue
        if arg == "--mode" and i + 1 < len(rest):
            mode = rest[i + 1]
            i += 2
            continue
        if arg == "--out" and i + 1 < len(rest):
            out = rest[i + 1]
            i += 2
            continue
        i += 1
    apply_it = "--apply" in rest
    if mode not in (None, "move", "link", "copy"):
        raise SystemExit("--mode 只认 move、link、copy")
    root = workspace.resolve(root)
    chosen = mode or ("move" if (dest or root) == root else "link")
    code, lines = migrate.run(root, dest or root, chosen, apply_it, out, __version__)
    for line in lines:
        print(line)
    if code == 0 and not apply_it:
        print("")
        print("没落盘。加 --apply 才动。")
    return code


def cmd_list():
    names = sorted(m.name for m in pkgutil.iter_modules([SCRIPTS_DIR]) if m.name != "lib_common")
    alias_of = {v: k for k, v in ALIASES.items()}
    for name in names:
        path = os.path.join(SCRIPTS_DIR, name + ".py")
        try:
            with open(path, encoding="utf-8") as fh:
                doc = ast.get_docstring(ast.parse(fh.read())) or ""
        except SyntaxError:
            doc = ""
        first = doc.strip().splitlines()[0] if doc.strip() else ""
        print("%-24s %-10s %s" % (name, alias_of.get(name, ""), first[:70]))
    return 0


def main(argv=None):
    envfile.load()
    argv = list(sys.argv[1:] if argv is None else argv)
    explicit_root, argv = split_root(argv)
    if not argv or argv[0] in ("-h", "--help"):
        print(HELP)
        return 0
    if argv[0] == "--version":
        print("book-corpus " + __version__)
        return 0

    cmd, rest = argv[0], argv[1:]
    if cmd == "model":
        return cmd_model(workspace.resolve(explicit_root), rest)
    if cmd == "sample":
        return cmd_sample(workspace.resolve(explicit_root))
    if cmd == "venv":
        return cmd_venv(workspace.resolve(explicit_root), "--check" in rest)
    if cmd == "rerank-setup":
        root = workspace.resolve(explicit_root)
        return rerankenv.main(["--root", root, *rest])
    if cmd == "rerank-serve":
        root = workspace.resolve(explicit_root)
        os.environ["BOOKS_ROOT"] = root
        from .scripts import rerank_client

        return rerank_client.main(rest)
    if cmd == "init":
        set_default = "--set-default" in rest or "--write-env" in rest
        no_env = "--no-env" in rest
        if set_default and no_env:
            raise SystemExit("--set-default 与 --no-env 不能同时使用")
        target = next((a for a in rest if not a.startswith("-")), None)
        if not target:
            raise SystemExit("init 要一个目录：book-corpus init <目录>")
        return cmd_init(
            target,
            "--force" in rest,
            "--no-pdf-venv" not in rest,
            set_default=set_default,
            no_env=no_env,
        )
    if cmd == "doctor":
        return cmd_doctor(workspace.resolve(explicit_root), "--json" in rest)
    if cmd == "list":
        return cmd_list()
    if cmd == "serve":
        from . import desktop_gateway

        serve_args = [*rest]
        if explicit_root:
            serve_args = ["--root", explicit_root, *serve_args]
        return desktop_gateway.main(serve_args)
    if cmd == "docs":
        return cmd_docs(rest)
    if cmd == "migrate":
        return cmd_migrate(explicit_root, rest)
    if cmd == "remap":
        return cmd_remap(explicit_root, rest)
    if cmd == "run":
        if not rest:
            raise SystemExit("run 要脚本名：book-corpus run <脚本> [参数...]")
        root = (
            ""
            if (rest[0] in ("normalize_md", "normalize_md.py") and "--md-dir" in rest)
            else workspace.resolve(explicit_root)
        )
        run_script(rest[0], rest[1:], root)
        return 0
    if cmd in ALIASES:
        target_script = ALIASES[cmd]
        if target_script == "normalize_md" and "--md-dir" in rest:
            root = ""
        elif target_script == "eval_embed_ab":
            from .scripts import layout as LY

            root = workspace.resolve(explicit_root) if explicit_root else (LY.find_root() or "")
        else:
            root = workspace.resolve(explicit_root)
        run_script(target_script, rest, root)
        return 0
    raise SystemExit("未知命令 %s。book-corpus --help 看全部。" % cmd)


if __name__ == "__main__":
    sys.exit(main())
