"""Release validation shared by dry runs, tags and the signed build."""
import re
import subprocess
import sys
from pathlib import Path


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def versions(project):
    def value(key):
        match = re.findall(r'^\s*' + key + r':\s*"?([0-9.]+)"?\s*$', project, re.M)
        if len(match) != 1:
            raise ValueError(f"Expected a single {key}")
        return match[0]
    return value("MARKETING_VERSION"), int(value("CURRENT_PROJECT_VERSION"))


def validate(tag, project, notes, previous):
    version, build = versions(project)
    if not re.fullmatch(r'v(0|[1-9]\d*)(\.(0|[1-9]\d*)){2}', tag) or tag != 'v' + version or build < 1:
        raise ValueError("Invalid stable version, build or mismatched tag")
    sections = re.split(r'^## ', notes, flags=re.M)[1:]
    if not any(section.partition('\n')[0] == version and section.partition('\n')[2].strip()
               for section in sections):
        raise ValueError(f"Add release notes under ## {version} in CHANGELOG.md")
    for old, number in previous:
        if tuple(map(int, version.split('.'))) <= tuple(map(int, old.split('.'))) or build <= number:
            raise ValueError(f"Version and build must exceed {old} ({number})")


def main():
    project = Path("project.yml").read_text()
    tag = sys.argv[1] if len(sys.argv) > 1 else 'v' + versions(project)[0]
    if len(sys.argv) > 1 and git("rev-parse", f"refs/tags/{tag}^{{commit}}") != git("rev-parse", "HEAD"):
        raise ValueError("Tag does not match HEAD")
    previous = []
    for ref in git("tag", "--merged", "HEAD").splitlines():
        if ref != tag and re.fullmatch(r'v\d+\.\d+\.\d+', ref):
            previous.append(versions(git("show", f"refs/tags/{ref}:project.yml")))
    validate(tag, project, Path("CHANGELOG.md").read_text(), previous)
    print(tag)


if __name__ == "__main__":
    main()
