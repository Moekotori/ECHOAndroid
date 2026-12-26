"""Build the offline Flutter asset from a local ECHO GPUI checkout."""
import argparse
import json
from pathlib import Path


CATEGORIES = {
    "chinese": "华语乐队",
    "japanese": "日系乐队",
    "japan": "日本女子乐队",
    "western": "欧美乐队",
    "classical": "古典乐团",
    "progressive": "前卫摇滚",
    "kpop": "K-pop",
}
ASSET = Path(__file__).resolve().parents[1] / "assets/bands/directory.json"


def generate(root):
    detail = root / "crates/echo-library/src/artist_detail"

    def read(name):
        return json.loads((detail / name).read_text(encoding="utf-8"))

    groups = []
    for file, category in CATEGORIES.items():
        for band in read(f"cast/catalog/{file}.json"):
            groups.append(dict(band, category=category))

    roster = read("cast/roster.json")
    aliases = {names[0]: names[1:] for names in roster["people"]}
    for group in roster["groups"]:
        name = group["name"]
        members = []
        for actor, role, part, former in group["members"]:
            member = {"name": actor, "aliases": aliases.get(actor, [])}
            if part:
                member["instrument"] = part
            if role:
                member.update(character=role, characterAliases=aliases.get(role, []))
            if former:
                member["former"] = True
            members.append(member)
        category = ("其他企划" if name in {"Sound Horizon", "X JAPAN", "スタァライト九九組"}
                    else "日本女子乐队")
        groups.append(dict(group, id="cast:" + name, aliases=aliases.get(name, []),
                           category=category, members=members))

    by_name = {g["name"]: g for g in groups}
    if len(by_name) != len(groups) or len({g["id"] for g in groups}) != len(groups):
        raise ValueError("Duplicate band name or identity")
    for project in read("profile/projects.json"):
        for name in project["bands"]:
            if name in by_name:
                by_name[name].setdefault("projects", []).append(
                    [project["name"], *project["aliases"]])
    # One group per line so source corrections stay reviewable.
    return "[\n" + ",\n".join(
        json.dumps(g, ensure_ascii=False, separators=(",", ":")) for g in groups
    ) + "\n]\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pc", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    content = generate(args.pc)
    if args.check:
        if ASSET.read_text(encoding="utf-8") != content:
            raise SystemExit("Band directory is out of date")
    else:
        ASSET.parent.mkdir(parents=True, exist_ok=True)
        ASSET.write_text(content, encoding="utf-8", newline="\n")
    print(f"{len(json.loads(content))} bands in {ASSET}")
