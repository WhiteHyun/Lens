#!/usr/bin/env python3
"""Checks a CloudKit schema export against the tables Lens syncs.

    xcrun cktool export-schema --team-id <team-id> \\
        --container-id iCloud.com.whitehyun.Lens --environment development \\
        --output-file /tmp/lens-development.ckdb
    scripts/cloudkit-schema.py /tmp/lens-development.ckdb
    scripts/cloudkit-schema.py /tmp/lens-development.ckdb --write /tmp/lens-new.ckdb

It reads the synced tables from PersonalSyncManager.swift and their columns
from the @Table structs, works out the fields the sync engine writes for
them, and lists the record types and fields the export lacks. With --write
it also writes the export with those added, for `cktool import-schema`.
Exits 1 when something is missing or has another type.

The steps around it are in docs/releasing.md.
"""

import argparse
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SYNC_MANAGER = "Modules/Clients/LensSync/Sources/PersonalSyncManager.swift"
MODIFIED = "sqlitedata_icloud_userModificationTime"

# SQLiteData: every value is encrypted, and a blob is an asset with its hash beside it.
FIELD_TYPES = {
    "UUID": "ENCRYPTED STRING",
    "String": "ENCRYPTED STRING",
    "Int": "ENCRYPTED INT64",
    "Bool": "ENCRYPTED INT64",
    "Double": "ENCRYPTED DOUBLE",
}
SYSTEM_FIELDS = [
    ('"___createTime"', "TIMESTAMP"),
    ('"___createdBy"', "REFERENCE"),
    ('"___etag"', "STRING"),
    ('"___modTime"', "TIMESTAMP"),
    ('"___modifiedBy"', "REFERENCE"),
    ('"___recordID"', "REFERENCE"),
]
GRANTS = ['GRANT WRITE TO "_creator"', 'GRANT CREATE TO "_icloud"', 'GRANT READ TO "_world"']


def fail(message):
    sys.exit(f"cloudkit-schema: {message}")


def synced_structs():
    source = open(os.path.join(ROOT, SYNC_MANAGER)).read()
    block = re.search(r"syncedTableNames: Set<String> = \[(.*?)\]", source, re.S)
    if not block:
        fail(f"syncedTableNames not found in {SYNC_MANAGER}")
    return re.findall(r"(\w+)\.tableName", block.group(1))


def table_structs():
    tables = {}
    pattern = re.compile(
        r'@Table(?:\("([^"]+)"\))?\s*\n(?:\s*(?:public|package|nonisolated)\s+)*struct\s+(\w+)[^{]*\{'
    )
    column = re.compile(r"\s*(?:public\s+|package\s+)?(?:let|var)\s+(\w+)\s*:\s*([^={]+?)\s*(?:=.*)?$")
    for path in glob.glob(os.path.join(ROOT, "Modules/**/Sources/*.swift"), recursive=True):
        source = open(path).read()
        for match in pattern.finditer(source):
            name = match.group(2)
            end, depth = match.end(), 1
            while depth and end < len(source):
                depth += {"{": 1, "}": -1}.get(source[end], 0)
                end += 1
            columns, depth = [], 0
            for line in source[match.end():end].split("\n"):
                found = column.match(line) if depth == 0 else None
                if found:
                    columns.append((found.group(1), found.group(2).strip()))
                depth += line.count("{") - line.count("}")
            tables[name] = (match.group(1) or name[0].lower() + name[1:] + "s", columns)
    return tables


def expected_fields(struct, columns):
    fields = {MODIFIED: "ENCRYPTED INT64"}
    for name, swift_type in columns:
        swift_type = swift_type.rstrip("?")
        if swift_type == "Data":
            fields[name] = "ASSET"
            fields[f"{name}_hash"] = "ENCRYPTED BYTES"
        elif swift_type in FIELD_TYPES:
            fields[name] = FIELD_TYPES[swift_type]
        else:
            fail(f"{struct}.{name} is {swift_type}: add how the engine stores it to FIELD_TYPES")
        fields[f"{MODIFIED}_{name}"] = "ENCRYPTED INT64"
    return fields


RECORD_TYPE = re.compile(r"RECORD TYPE (\w+) \((.*?)\n\s*\);", re.S)


def exported_fields(schema):
    types = {}
    for match in RECORD_TYPE.finditer(schema):
        fields = {}
        for line in match.group(2).split("\n"):
            line = line.strip().rstrip(",")
            if line and not line.startswith("GRANT") and not line.startswith('"___'):
                name, field_type = line.split(None, 1)
                fields[name] = field_type.strip()
        types[match.group(1)] = fields
    return types


def render(name, fields):
    rows = SYSTEM_FIELDS + sorted(fields.items())
    width = max(len(row[0]) for row in rows)
    lines = [f"        {field.ljust(width)} {field_type}" for field, field_type in rows]
    lines += [f"        {grant}" for grant in GRANTS]
    return f"RECORD TYPE {name} (\n" + ",\n".join(lines) + "\n    );"


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("export", help="a schema from `cktool export-schema`")
    parser.add_argument("--write", metavar="FILE", help="write the export with what it lacks added")
    arguments = parser.parse_args()

    schema = open(arguments.export).read()
    exported = exported_fields(schema)
    structs = table_structs()
    merged, problems = schema, 0
    for struct in synced_structs():
        if struct not in structs:
            fail(f"no @Table struct named {struct}")
        table, columns = structs[struct]
        expected = expected_fields(struct, columns)
        if table not in exported:
            print(f"missing type   {table} ({len(expected)} fields)")
            merged = merged.rstrip("\n") + "\n\n    " + render(table, expected) + "\n"
            problems += 1
            continue
        have = exported[table]
        for field, field_type in expected.items():
            if field not in have:
                print(f"missing field  {table}.{field} {field_type}")
                problems += 1
            elif have[field] != field_type:
                # CloudKit: a deployed field can't change its type.
                print(f"wrong type     {table}.{field} is {have[field]}, the engine writes {field_type}")
                problems += 1
        if any(field not in have for field in expected):
            block = re.search(r"RECORD TYPE " + table + r" \(.*?\n\s*\);", merged, re.S)
            merged = merged[: block.start()] + render(table, {**expected, **have}) + merged[block.end():]

    if arguments.write:
        with open(arguments.write, "w") as output:
            output.write(merged)
        print(f"wrote {arguments.write}")
    if problems:
        sys.exit(1)
    print(f"ok: {len(synced_structs())} synced record types match")


if __name__ == "__main__":
    main()
