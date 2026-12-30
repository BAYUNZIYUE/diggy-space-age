"""场景世界离线榜单升级。无参数时选择存档，用 --check ZIP 只检查兼容性。"""
import argparse
from copy import copy
import hashlib
import os
from pathlib import Path
import shutil
from tempfile import NamedTemporaryFile
from zipfile import ZipFile


SCENARIO = Path(__file__).resolve().parents[1]
SCREEN = "ui/screens/leaderboard.lua"
TABLE = "ui/components/data_table.lua"
TOKENS = "ui/tokens.lua"
# 整份替换的榜单界面须与已核对的版本一致。早期版本的提示显示击杀分。
OLD_SCREEN = "5d104492032f18630c46e080e3b3bbb2385eff0e65a95821e44971c94ea42d81"
OLD_SCORE_SCREEN = "bf3532635fd2c0a69436833da43e5942005fb7cfa35f3be806c26079b2830e18"
NEW_SCREEN = "dbe9273eb4ff7165d38c1ce8b2a7aa1c4236308b8d9bb97774b234b037db7486"


def digest(text):
    return hashlib.sha256(text.replace("\r\n", "\n").encode()).hexdigest()


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f"脚本无法唯一定位 {old}，已停止升级。")
    return text.replace(old, new)


def source_line(file, prefix):
    lines = (SCENARIO / file).read_text(encoding="utf-8").splitlines()
    matches = [s for s in lines if s.strip().startswith(prefix)]
    if len(matches) != 1:
        raise ValueError(f"请使用配套的场景文件 {file}。")
    return matches[0]


def changes(archive):
    names = archive.namelist()
    roots = [n.split("/")[0] for n in names if n.count("/") == 1 and n.endswith("/script.dat")]
    if len(roots) != 1 or len(set(names)) != len(names):
        raise ValueError("请选择一个完整的 Factorio 存档 ZIP。")
    root = roots[0] + "/"

    def read(file):
        if root + file not in names:
            raise ValueError(f"存档缺少 {file}，无法升级。")
        return archive.read(root + file).decode("utf-8")

    config = read("config.lua")
    if "场景世界" not in config or "Stats.top_players(Config.leaderboard.top_players)" not in read("milestones.lua"):
        raise ValueError("无法识别此存档的场景世界里程碑脚本。")
    if "top_players = 6," in config:
        raise ValueError("此存档已配置前六名，无需重复升级。")
    config = replace_once(config, "top_players = 4,", "top_players = 6,")
    old = digest(read(SCREEN))
    if old not in (OLD_SCREEN, OLD_SCORE_SCREEN):
        raise ValueError("旧榜单界面版本不匹配，已停止以保留自定义内容。")
    screen = (SCENARIO / SCREEN).read_text(encoding="utf-8")
    if digest(screen) != NEW_SCREEN:
        raise ValueError("升级工具与场景榜单版本不匹配。")
    if old == OLD_SCORE_SCREEN:
        screen = screen.replace("击杀 %d", "击杀分 %d").replace("snapshot.kills", "snapshot.kill_score")

    tokens, table = read(TOKENS), read(TABLE)
    if "leaderboard_ids" in tokens or "column.wrap" in table:
        raise ValueError("检测到已有配色或换行改动，已停止升级。")
    palette = source_line(TOKENS, "leaderboard_ids = ")
    wrap = source_line(TABLE, "if not header and column.wrap ")
    tokens = replace_once(tokens, "T.color = {", "T.color = {\n" + palette)
    anchor = "    H.set_width(cell, column.width)"
    table = replace_once(table, anchor, anchor + "\n" + wrap)
    return {root + "config.lua": config, root + SCREEN: screen, root + TOKENS: tokens, root + TABLE: table}


def upgrade(path, check=False):
    target = path.with_name(path.stem + "-排行榜前六.zip")
    with ZipFile(path) as archive:
        edits = changes(archive)
        if check:
            return "脚本兼容，未写入存档。"
        if target.exists():
            raise FileExistsError(f"已有同名文件，请先另存已有副本。\n{target}")
        # 在同一目录构建并校验完整副本，全程只读原档。
        with NamedTemporaryFile(dir=path.parent, suffix=".tmp", delete=False) as temp:
            tmp = Path(temp.name)
        try:
            with ZipFile(tmp, "w") as out:
                out.comment = archive.comment
                for entry in archive.infolist():
                    if entry.filename in edits:
                        out.writestr(copy(entry), edits[entry.filename])
                    else:
                        with archive.open(entry) as src, out.open(copy(entry), "w") as dst:
                            shutil.copyfileobj(src, dst, 1024 * 1024)
            with ZipFile(tmp) as result:
                if result.testzip() is not None:
                    raise ValueError("副本校验失败。")
            # Windows 上 rename 拒绝覆盖，其他平台用独占硬链接。
            if os.name == "nt":
                tmp.rename(target)
            else:
                os.link(tmp, target)
        finally:
            tmp.unlink(missing_ok=True)
    return f"原档已保留，请加载新副本。\n{target}\n\n旧成绩按已保存的 ID 着色，新成绩最多记录 6 人。"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("save", type=Path, nargs="?")
    args = parser.parse_args()
    if args.save:
        try:
            print(upgrade(args.save, args.check))
        except Exception as exc:
            parser.error(str(exc))
    else:
        from tkinter import Tk, filedialog, messagebox
        Tk().withdraw()
        title = "场景世界 · 排行榜前六"
        selected = filedialog.askopenfilename(
            title="选择旧存档，将在同目录生成升级副本并保留原档",
            initialdir=Path(os.environ["APPDATA"]) / "Factorio" / "saves",
            filetypes=[("Factorio 存档", "*.zip")])
        if selected:
            try:
                messagebox.showinfo(title, upgrade(Path(selected), args.check))
            except Exception as exc:
                messagebox.showerror(title, str(exc))
