#!/usr/bin/env python3
import json
import sys
import warnings
warnings.simplefilter("ignore")
import os
from jsonschema import Draft202012Validator
from referencing import Registry, Resource

def main():
    if len(sys.argv) < 4:
        print("Usage: validate.py <schema.json> <def_name> <reply_file>...")
        sys.exit(1)

    schema_file = sys.argv[1]
    def_name = sys.argv[2]
    reply_files = sys.argv[3:]

    with open(schema_file) as f:
        schema = json.load(f)

    if def_name not in schema.get('$defs', {}):
        print(f"Definition '{def_name}' not found in schema")
        sys.exit(1)

    registry = Registry().with_resource(
        '', Resource.from_contents(schema)
    )
    validator = Draft202012Validator(schema, registry=registry)

    has_failure = False
    for reply_file in reply_files:
        try:
            with open(reply_file) as f:
                reply = json.load(f)
        except json.JSONDecodeError as e:
            print(f"{reply_file}: Invalid JSON: {e}")
            has_failure = True
            continue

        ref_schema = {"$ref": f"#/$defs/{def_name}"}
        errors = list(validator.iter_errors(reply, _schema=ref_schema))
        if errors:
            for err in errors:
                path = ' -> '.join(str(p) for p in err.path) if err.path else '(root)'
                print(f"{reply_file}: {path}: {err.message}")
            has_failure = True

    sys.exit(1 if has_failure else 0)

if __name__ == '__main__':
    main()