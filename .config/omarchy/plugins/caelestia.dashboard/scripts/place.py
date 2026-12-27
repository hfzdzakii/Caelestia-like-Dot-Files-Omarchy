#!/usr/bin/env python3
"""Where this laptop is, and that country's holidays.

  place.py location       {"name", "latitude", "longitude", "country"}
  place.py holidays CC    {"country", "fetchedAt", "days": {"2027-01-01": [{"name", "kind"}]}}

The location is the one Omarchy uses for weather: `omarchy weather location
--set`, or found from the IP address. Holidays come from Google's public
calendars. kind is "public", "joint" (a bridge day, cuti bersama) or "observance".
"""
import datetime
import json
import os
import re
import sys
import time
import urllib.request
from pathlib import Path

LOCATION_FILE = Path.home() / ".local/state/omarchy/settings/weather.json"
FALLBACK = {"name": "Jakarta", "latitude": -6.2, "longitude": 106.82, "country": "ID"}

# Calendars with an older name; every other country is "<code>.official".
CALENDARS = {
    "AU": "australian", "AT": "austrian", "BR": "brazilian", "CA": "canadian", "CN": "china", "DK": "danish",
    "NL": "dutch", "FI": "finnish", "FR": "french", "DE": "german", "GR": "greek", "HK": "hong_kong",
    "IN": "indian", "ID": "indonesian", "IE": "irish", "IT": "italian", "JP": "japanese", "MY": "malaysia",
    "MX": "mexican", "NZ": "new_zealand", "NO": "norwegian", "PH": "philippines", "PL": "polish",
    "PT": "portuguese", "RU": "russian", "SA": "saudiarabian", "SG": "singapore", "ZA": "sa",
    "KR": "south_korea", "ES": "spain", "SE": "swedish", "TW": "taiwan", "TR": "turkish", "GB": "uk", "US": "usa", "VN": "vietnamese",
}


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "omarchy-shell"})
    with urllib.request.urlopen(request, timeout=10) as response:
        return response.read().decode("utf-8", "replace")


def location():
    place = {}
    try:
        stored = json.loads(LOCATION_FILE.read_text())
        place = {key: stored[key] for key in FALLBACK if stored.get(key)}
    except (OSError, ValueError, AttributeError):
        pass
    if len(place) < len(FALLBACK):
        try:
            found = json.loads(fetch("https://geo.omarchy.org/"))
        except (OSError, ValueError):
            found = {}
        # A stored city keeps its own coordinates; only the missing parts are filled in.
        source = {**FALLBACK, **{key: found[key] for key in FALLBACK if found.get(key)}}
        if "latitude" not in place:
            place = {**{key: source[key] for key in ("name", "latitude", "longitude")}, **place}
        place.setdefault("country", source["country"])
    return place


def kind_of(name, description):
    if re.search(r"\bjoint holiday\b", name, re.I):
        return "joint"
    return "public" if description.startswith("Public holiday") else "observance"


def holidays(country):
    calendar = CALENDARS.get(country, country.lower() + ".official")
    ics = fetch(f"https://calendar.google.com/calendar/ical/en.{calendar}%23holiday%40group.v.calendar.google.com/public/basic.ics")
    days = {}
    for event in re.sub(r"\r?\n[ \t]", "", ics).split("BEGIN:VEVENT")[1:]:
        fields = dict(re.findall(r"^(DTSTART|SUMMARY|DESCRIPTION)[^:\r\n]*:([^\r\n]*)", event, re.M))
        date = fields.get("DTSTART", "")
        name = re.sub(r"\\([,;\\])", r"\1", fields.get("SUMMARY", "")).strip()
        if not re.fullmatch(r"\d{8}", date) or not name:
            continue
        key = datetime.datetime.strptime(date, "%Y%m%d").strftime("%Y-%m-%d")
        days.setdefault(key, []).append({"name": name, "kind": kind_of(name, fields.get("DESCRIPTION", ""))})
    if not days:
        raise ValueError("empty calendar")
    order = ("public", "joint", "observance")
    for entries in days.values():
        entries.sort(key=lambda entry: order.index(entry["kind"]))
    return {"country": country, "fetchedAt": int(time.time() * 1000), "days": dict(sorted(days.items()))}


if __name__ == "__main__":
    args = sys.argv[1:]
    try:
        if args == ["location"]:
            print(json.dumps(location()))
        elif len(args) == 2 and args[0] == "holidays" and re.fullmatch(r"[A-Z]{2}", args[1]):
            print(json.dumps(holidays(args[1])))
        else:
            sys.exit(__doc__)
    except (OSError, ValueError) as error:
        sys.exit(f"place.py: {error}")
