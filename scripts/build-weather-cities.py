#!/usr/bin/env python3
"""Build Pi's weather city index from the GeoNames download files."""

import argparse
from collections import defaultdict
from io import TextIOWrapper
from pathlib import Path
from zipfile import ZipFile


# GeoNames uses these numeric administrative codes for Australia and Canada.
REGION_ABBREVIATIONS = {
    "AU.01": "ACT", "AU.02": "NSW", "AU.03": "NT", "AU.04": "QLD",
    "AU.05": "SA", "AU.06": "TAS", "AU.07": "VIC", "AU.08": "WA",
    "CA.01": "AB", "CA.02": "BC", "CA.03": "MB", "CA.04": "NB",
    "CA.05": "NL", "CA.07": "NS", "CA.08": "ON", "CA.09": "PE",
    "CA.10": "QC", "CA.11": "SK", "CA.12": "YT", "CA.13": "NT", "CA.14": "NU",
}


def read_cities(path):
    with ZipFile(path) as archive:
        info = archive.getinfo("cities5000.txt")
        with TextIOWrapper(archive.open(info), encoding="utf-8") as lines:
            cities = [line.rstrip("\r\n").split("\t") for line in lines]
    cities = [
        city for city in cities
        if city[1] and city[8] and city[17] and city[7] not in {"PPLX", "PPLH", "PPLQ", "PPLW"}
    ]
    cities.sort(key=lambda city: (-int(city[14] or 0), int(city[0])))
    date = "%04d-%02d-%02d" % info.date_time[:3]
    return cities, date


def read_english_names(path, city_ids):
    names = defaultdict(set)
    with ZipFile(path) as archive:
        with TextIOWrapper(archive.open("alternateNamesV2.txt"), encoding="utf-8") as lines:
            for line in lines:
                _, city_id, language, name, *_ = line.rstrip("\r\n").split("\t")
                if language == "en" and city_id in city_ids and name and "|" not in name:
                    names[city_id].add(name)
    return names


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dump_directory", type=Path, help="Directory with the three GeoNames downloads")
    args = parser.parse_args()
    source = args.dump_directory
    cities, date = read_cities(source / "cities5000.zip")
    names = read_english_names(source / "alternateNamesV2.zip", {city[0] for city in cities})
    with (source / "admin1CodesASCII.txt").open(encoding="utf-8") as lines:
        regions = {fields[0]: fields[1] for fields in (line.split("\t") for line in lines)}

    destination = Path(__file__).resolve().parents[1]
    destination /= "Packages/PiAppleTools/Sources/PiAppleTools/Resources/WeatherCities.tsv"
    with destination.open("w", encoding="utf-8", newline="\n") as output:
        output.write(
            f"# GeoNames https://www.geonames.org/export/ | CC BY 4.0 https://creativecommons.org/licenses/by/4.0/ | "
            f"{date} extract adapted and sorted by population | name, aliases separated by |, latitude, longitude, "
            "country code, region abbreviation, region, time zone\n"
        )
        for city in cities:
            city_id, name, ascii_name = city[:3]
            country, region = city[8], city[10]
            region_id = f"{country}.{region}"
            abbreviation = region if country == "US" else REGION_ABBREVIATIONS.get(region_id, "")
            aliases = names[city_id] | {ascii_name}
            if city_id == "2867714":
                aliases.add("München")
            aliases.difference_update({"", name})
            row = (name, "|".join(sorted(aliases)), city[4], city[5], country, abbreviation,
                   regions.get(region_id, ""), city[17])
            output.write("\t".join(row) + "\n")


if __name__ == "__main__":
    main()
