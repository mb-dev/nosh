#!/usr/bin/env python3
"""Writes the restaurants the app can match offline, from Overture Maps.

    python3 -m venv /tmp/duck && /tmp/duck/bin/pip install duckdb
    /tmp/duck/bin/python scripts/update-places.py 2026-12-16.0
    ... --box=-122.7,37.1,-121.6,38.2      (west,south,east,north; Bay Area)

One line per place: id, name, address, area, phone, website, cuisine, lat, lng.
Overture lists some closed restaurants as open, so its status is left out.
"""
import argparse, os, duckdb

args = argparse.ArgumentParser()
args.add_argument("release")
args.add_argument("--box", default="-122.7,37.1,-121.6,38.2")
args = args.parse_args()
west, south, east, north = map(float, args.box.split(","))
out = os.path.join(os.path.dirname(__file__), "..", "App", "Resources", "places.tsv")
root = f"s3://overturemaps-us-west-2/release/{args.release}/"

db = duckdb.connect()
db.execute("install httpfs; load httpfs; install spatial; load spatial; set s3_region='us-west-2'")
db.execute(f"""create table food as
  select id, names.primary as name, addresses[1] as a, phones[1] as phone, websites[1] as website, taxonomy.primary as kind,
         (bbox.xmin + bbox.xmax) / 2 as lng, (bbox.ymin + bbox.ymax) / 2 as lat
  from read_parquet('{root}theme=places/type=place/*')
  where bbox.xmin between {west} and {east} and bbox.ymin between {south} and {north}
    and list_contains(taxonomy.hierarchy, 'food_and_drink') and names.primary is not null
    and addresses[1].freeform is not null""")
db.execute(f"""create table hoods as
  select names.primary as name, geometry, bbox, case subtype when 'neighborhood' then 0 when 'macrohood' then 1 else 2 end as rank
  from read_parquet('{root}theme=divisions/type=division_area/*')
  where subtype in ('neighborhood', 'macrohood') and class = 'land'
    and bbox.xmax > {west} and bbox.xmin < {east} and bbox.ymax > {south} and bbox.ymin < {north}""")
rows = db.execute("""
  select f.id, f.name, a.freeform, a.locality, a.region, a.postcode, phone, website, kind, lat, lng,
         (select h.name from hoods h where f.lng between h.bbox.xmin and h.bbox.xmax and f.lat between h.bbox.ymin and h.bbox.ymax
            and st_contains(h.geometry, st_point(f.lng, f.lat)) order by rank limit 1)
  from food f order by f.id""").fetchall()

def clean(text): return " ".join((text or "").split())

def cuisine(kind):
    words = (kind or "").removesuffix("_restaurant").replace("_", " ")
    return "" if words in ("", "restaurant", "food and drink", "bar", "casual eatery") else words.title()

with open(out, "w") as file:
    for id, name, street, city, region, postcode, phone, website, kind, lat, lng, hood in rows:
        address = ", ".join(filter(None, [clean(street), clean(city), clean(f"{(region or '').removeprefix('US-')} {(postcode or '').split('-')[0]}")])) if street else ""
        file.write("\t".join([id, clean(name), address, clean(hood or city), clean(phone), clean((website or '').split('?')[0]), cuisine(kind), f"{lat:.6f}", f"{lng:.6f}"]) + "\n")
print(len(rows), "places,", sum(1 for r in rows if r[11]), "with a neighborhood,", os.path.getsize(out) // 1024, "KB")
