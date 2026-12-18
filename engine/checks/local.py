"""What -l/--local produces, and -t/--twelve-hour with local, which nothing
else here asks about.

Every other conversion is held against Python: -r, -u, -o and -s in
timestamps.py, -d in durations.py. -l appeared only in exit_status.py, which
asks whether it fails correctly, and in option_matrix.py, which asks whether
it runs. What it writes had no model behind it, and it is the conversion the
help calls the difficult one, the only one whose answer depends on more than
the record.

Three properties, held differently, because they do not rest on the same
things.

Held everywhere, at any date:

  the instant does not move.  -l re-expresses a moment in some zone's clock;
  the moment is the record's and no database has an opinion about it.  Read
  the output back and it must name the instant the input named.

  no offset carries a seconds part.  RFC3339 writes +HH:MM and has nowhere to
  put seconds, so where a zone's offset is not whole minutes the help says the
  result is parse_err rather than a timestamp naming a different instant.  That
  the written ones are all whole minutes can be checked without asking anybody
  what the offset should have been.

Held where the two databases agree, which is modern dates:

  the clock reading matches Python's.  This is the part with a caveat, and the
  caveat is the point of the window.  csvdt carries its own copy of the IANA
  data (the help says so, and says why) and a host carries another.  For
  recent decades they agree; before standard time they do not, and not
  narrowly.  Measured here once: the bundled copy has Europe/Amsterdam on
  +00:17:30 until 1892 and +00:00 after it, where a host's tzdata built with
  the backzone data had +00:19:32 through 1937.  A differential run over those years would report twenty
  minutes of divergence a hundred times over, and none of it would be a fault
  in csvdt.  So the comparison runs from FIRST_COMPARABLE_YEAR, and the older
  dates are still exercised: by the two properties above, which no database
  can disagree with.

Held unless the two releases differ:

  a clock reading that differs only because the host's tzdata and the copy
  inside csvdt are different releases.  A zone's rules change between
  releases, including rules for dates still to come (tzdata 2026f disagrees
  with 2025b about America/Inuvik in 2031), and no
  amount of care in csvdt can make it agree with a newer or older database.
  Where the two releases are known and differ, an offset the host disagrees
  with is reported as a difference between releases, naming both, and does
  not fail the check.  Where they are the same release, or either is not
  known, it is a divergence.  The other two properties, and the minutes of a
  clock reading given the offset, are never excused this way.

Reported rather than held:

  which copy of the data answered.  The help promises the rules come "from the
  IANA data compiled into this binary rather than the machine's", and the run
  above cannot test that: inside the window the two agree, so a csvdt
  reading the host's files passes every line of it, and so would one that
  swapped the named zone for the host's own zone file of that name.  Europe/Amsterdam in 1900 can tell them apart on this host, and the
  summary says which answered.  It can confirm the binary's own data and never
  quite the opposite: where both copies would refuse the instant, or both give
  the same offset at that one instant, the answer fits either story, whatever
  the two releases say elsewhere.  So it is printed, and a run
  that stops saying "the binary's" is the thing to look at.

-t/--twelve-hour with local asks the same rules the other way round, from a
wall-clock reading to its offset, inside the window. Python's zoneinfo gives
a reading two offsets, one per fold, and they differ exactly where the
reading is skipped or repeated, which is where the help says parse_err; a
settled reading must come back on the offset Python gives it. A difference
in offset is excused between releases as above.

The zone can also be named in the command, -l0,ZONE and -t0,ZONE, in place
of TZ. Each is run with TZ set to another zone and must write exactly what
the TZ run wrote, so what is held of one is held of the other, and a named
zone passed over for TZ would show. -t0,ZONE,Z, read on the zone and written
in UTC, must name the instant the TZ run named, on +00:00. Where the TZ run
wrote parse_err, it must too, unless the reading was settled on an offset
that is not whole minutes: the TZ run cannot write that offset, but UTC can
write the instant, which must then be the reading less Python's offset.
-t0,Z,ZONE, the other way round, reads each reading as UTC and must write
it on the clock Python gives ZONE at that instant, or parse_err where that
offset is not whole minutes; an offset differing only between releases is
excused as above.

The zones are the ones both sides know, since csvdt refuses a zone its own
data lacks and Python cannot referee one it lacks either.
"""
import os, random, re, sys
from datetime import datetime, timedelta, timezone
from zoneinfo import TZPATH, ZoneInfo, available_timezones

import harness


# Where the bundled data and a host's can be relied on to say the same thing.
# The disagreements are in the era before standard time, when an offset was a
# town's longitude and the databases record different guesses at it.
FIRST_COMPARABLE_YEAR = 1970

# How many differences between releases are listed in full.
RELEASE_DIFFERENCES_SHOWN = 5

# Zones worth naming rather than drawing: a southern-hemisphere DST, the
# half-hour and three-quarter-hour offsets, one that abolished DST recently,
# one that never had it, and the two the help names for their sub-minute
# history.
NAMED = ["Europe/Oslo", "America/New_York", "Australia/Sydney", "Asia/Kolkata",
         "Pacific/Chatham", "Asia/Tokyo", "Europe/Moscow", "America/Sao_Paulo",
         "Africa/Monrovia", "Europe/Amsterdam", "Pacific/Kiritimati", "UTC"]


def host_tzdata_release():
    """The release of the tzdata this Python reads, such as "2026f", or None.

    Taken from the `tzdata.zi` file (or `+VERSION`) in the first directory of
    `zoneinfo.TZPATH` that has one, else from the `tzdata` package.  None
    where the host does not say, which the caller treats as unknown.
    """
    for directory in TZPATH:
        try:
            with open(os.path.join(directory, "tzdata.zi")) as handle:
                found = re.match(r"# version (\S+)", handle.readline())
            if found:
                return found.group(1)
        except OSError:
            pass
        try:
            with open(os.path.join(directory, "+VERSION")) as handle:
                return handle.read().strip() or None
        except OSError:
            pass
    try:
        import tzdata
        return tzdata.IANA_VERSION
    except (ImportError, AttributeError):
        return None


def bundled_tzdata_release():
    """The release of the tzdata inside the binary, from its `--version`."""
    found = re.search(r"IANA tzdata (\S+?)\)",
                      harness.text(harness.run(["--version"]).stdout))
    return found.group(1) if found else None


def releases_differ(host, bundled):
    """Whether the two tzdata releases are both known and not the same."""
    return bool(host and bundled and host != bundled)


def zones_both_sides_know():
    """The zones this Python and this csvdt can both speak for."""
    mine = available_timezones()
    known = []
    for zone in sorted(mine):
        if zone in NAMED:
            continue
        known.append(zone)
    return known


def run(rows, zone, action="-l0"):
    """Convert column 0 with ACTION, TZ naming ZONE, and give back what came
    out of it."""
    body = "when\n" + "".join(row + "\n" for row in rows)
    environment = dict(os.environ, TZ=zone)
    done = harness.run(["-H", "-p", action], body, env=environment, timeout=120)
    # Exit 1 where nothing converted is a documented answer, not a failure to
    # read: a row whose zone has a sub-minute offset is written parse_err, and
    # a file of nothing else converted nothing. The output is still the
    # output, so what decides here is whether the rows came back.
    out = done.stdout.decode().splitlines()[1:]
    if len(out) != len(rows):
        return None
    return [line.split(",")[1] if "," in line else line for line in out]


def agrees_when_named(rows, zone, action, from_tz, bad):
    """Run ACTION on ROWS with ZONE named in the command and TZ naming another
    zone, and count the rows written as FROM_TZ, the TZ run's output, has
    them. A row written otherwise is added to BAD."""
    elsewhere = "America/Chicago" if zone == "Pacific/Chatham" else "Pacific/Chatham"
    produced = run(rows, elsewhere, f"{action},{zone}")
    if produced is None:
        bad.append((zone, "-", f"the {action},{zone} run failed", ""))
        return 0
    agreed = 0
    for row, by_name, by_tz in zip(rows, produced, from_tz):
        if by_name == by_tz:
            agreed += 1
        else:
            bad.append((zone, row, by_name, f"TZ={zone} {action} wrote {by_tz}"))
    return agreed


def same_instant_in_utc(rows, readings, here, zone, from_tz, bad):
    """Run -t0,ZONE,Z on ROWS, the 12-hour forms of READINGS, and count the
    rows naming the instant FROM_TZ, the TZ run's output, names, on +00:00.
    Where FROM_TZ has parse_err the row must be parse_err too, unless HERE,
    ZONE's rules in Python, settles the reading on an offset that is not
    whole minutes; then it must be the reading less that offset, in UTC.
    A row written otherwise is added to BAD."""
    produced = run(rows, "Pacific/Chatham", f"-t0,{zone},Z")
    if produced is None:
        bad.append((zone, "-", f"the -t0,{zone},Z run failed", ""))
        return 0
    agreed = 0
    for row, reading, in_utc, by_tz in zip(rows, readings, produced, from_tz):
        offset = settled_offset(reading, here)
        if by_tz == "parse_err" and offset is not None and offset.total_seconds() % 60:
            want = (reading - offset).replace(tzinfo=timezone.utc)
            fits = in_utc != "parse_err" and in_utc.endswith("+00:00") \
                and datetime.fromisoformat(in_utc) == want
        elif by_tz == "parse_err" or in_utc == "parse_err":
            fits = in_utc == by_tz
        else:
            written = datetime.fromisoformat(in_utc)
            fits = written == datetime.fromisoformat(by_tz) and in_utc.endswith("+00:00")
        if fits:
            agreed += 1
        else:
            bad.append((zone, row, in_utc, f"-t0,{zone},Z where TZ={zone} -t0,local wrote {by_tz}"))
    return agreed


def written_on_zone(rows, readings, here, zone, bad, offsets_bad):
    """Run -t0,Z,ZONE on ROWS, the 12-hour forms of READINGS, and count the
    rows written as HERE, ZONE's rules in Python, puts each reading taken as
    UTC: the same instant on Python's offset, or parse_err where that offset
    is not whole minutes. A wrong instant or a missing parse_err is added to
    BAD, an offset Python disagrees with to OFFSETS_BAD."""
    produced = run(rows, "Pacific/Chatham", f"-t0,Z,{zone}")
    if produced is None:
        bad.append((zone, "-", f"the -t0,Z,{zone} run failed", ""))
        return 0
    agreed = 0
    for row, reading, wrote in zip(rows, readings, produced):
        want = reading.replace(tzinfo=timezone.utc).astimezone(here)
        # On a fixed offset, since Python compares a reading in a repeated
        # hour as unequal to every other time (PEP 495).
        want = want.astimezone(timezone(want.utcoffset()))
        if want.utcoffset().total_seconds() % 60:
            if wrote == "parse_err":
                agreed += 1
            else:
                bad.append((zone, row, wrote, "-t0,Z where Python's offset has seconds"))
            continue
        if wrote == "parse_err":
            bad.append((zone, row, wrote, f"-t0,Z where Python writes {want.isoformat()}"))
            continue
        back = datetime.fromisoformat(wrote)
        if back != want:
            bad.append((zone, row, wrote, f"-t0,Z names another instant than {want.isoformat()}"))
        elif back.utcoffset() != want.utcoffset():
            offsets_bad.append((zone, row, wrote, f"-t0,Z offset {back.utcoffset()} where this "
                                f"host's tzdata says {want.utcoffset()}"))
        else:
            agreed += 1
    return agreed


def transitions(zone, rng, how_many):
    """Instants either side of the zone's DST changes, and some drawn ones.

    The changes are where an implementation earns its keep: an hour that
    happens twice, an hour that never happens, and the minute on each side of
    both.  Found by walking the offset rather than by asking the database for
    its transition list, which zoneinfo does not offer.
    """
    picked = []
    here = ZoneInfo(zone)
    year = rng.randint(FIRST_COMPARABLE_YEAR, 2035)
    moment = datetime(year, 1, 1, tzinfo=timezone.utc)
    was = moment.astimezone(here).utcoffset()
    for _ in range(366 * 2):
        moment += timedelta(hours=12)
        now = moment.astimezone(here).utcoffset()
        if now != was:
            # The half-day the change fell inside, from both sides and close.
            for delta in (-timedelta(hours=13), -timedelta(minutes=1),
                          timedelta(0), timedelta(minutes=1)):
                picked.append(moment + delta)
            was = now
        if len(picked) >= how_many:
            break
    while len(picked) < how_many:
        picked.append(datetime(rng.randint(FIRST_COMPARABLE_YEAR, 2035),
                               rng.randint(1, 12), rng.randint(1, 28),
                               rng.randint(0, 23), rng.randint(0, 59),
                               tzinfo=timezone.utc))
    return picked[:how_many]


def twelve_hour(reading):
    """READING, a naive datetime, as -t/--twelve-hour reads it."""
    hour = reading.hour % 12 or 12
    half = "AM" if reading.hour < 12 else "PM"
    return (f"{reading.year:04d}/{reading.month:02d}/{reading.day:02d} "
            f"{hour}:{reading.minute:02d}:{reading.second:02d} {half}")


def settled_offset(reading, here):
    """The offset ZONE's rules give a wall-clock READING, or None where they
    give none or two: in a gap both of Python's folds name an offset, and they
    differ, as they do in a fold, which is the test PEP 495 offers."""
    first = reading.replace(tzinfo=here, fold=0).utcoffset()
    second = reading.replace(tzinfo=here, fold=1).utcoffset()
    return first if first == second else None


def old_instants(rng, how_many):
    """Dates before the window, for the properties no database can dispute."""
    return [datetime(rng.randint(1, 1969), rng.randint(1, 12),
                     rng.randint(1, 28), rng.randint(0, 23), rng.randint(0, 59),
                     tzinfo=timezone.utc)
            for _ in range(how_many)]


def offset_is_whole_minutes(text):
    """Whether a written timestamp's offset has no seconds part.

    True of anything RFC3339 can express at all: the format stops at minutes.
    So this is really asking whether csvdt wrote something outside the format,
    which is the failure the whole-minute rule exists to prevent.
    """
    tail = text[-6:]
    return (len(text) >= 6 and tail[0] in "+-" and tail[3] == ":") or \
        text.endswith("Z")


def which_database(bad):
    """Whether the rules came from the binary, as the help says they do.

    "The rules, from the IANA data compiled into this binary rather than the
    machine's" is a promise about where an answer comes from, and the run
    above cannot test it: inside the comparison window the two databases
    agree, so a csvdt reading the host's data would pass every line of it.
    A csvdt that replaced the named zone with the host's zone file of that
    name would pass it.

    Where they disagree, the disagreement is the instrument.  An older host's
    tzdata had Europe/Amsterdam on +00:19:32 in 1900; the bundled copy has it
    on +00:00.  So csvdt writing the host's answer there is csvdt reading the
    host's database.

    Nothing to be done on a host whose tzdata happens to agree with the
    bundled copy at this instant: there is no difference to see, and saying
    so is better than a check that quietly tests nothing.  That says nothing
    about other zones or dates, where the releases can still differ.
    """
    zone, when = "Europe/Amsterdam", datetime(1900, 6, 15, 12, tzinfo=timezone.utc)
    host = when.astimezone(ZoneInfo(zone)).utcoffset()
    sub_minute = host.total_seconds() % 60 != 0
    produced = run([when.isoformat().replace("+00:00", "Z")], zone)
    if not produced:
        bad.append((zone, when.isoformat(), "-", "the run failed"))
        return "could not be asked"
    wrote = produced[0]

    if wrote == "parse_err":
        # A sub-minute offset in whichever copy answered. If the host's is
        # sub-minute too, both stories fit and this instant settles nothing.
        return ("the machine's" if not sub_minute
                else "not distinguishable here (both copies refuse this one)")

    try:
        back = datetime.fromisoformat(wrote)
    except ValueError:
        bad.append((zone, when.isoformat(), wrote, "unreadable"))
        return "could not be asked"

    if sub_minute:
        # The host would have had to refuse it, and this did not.
        return "the binary's"
    if back.utcoffset() != host:
        return "the binary's"
    return ("not distinguishable here (at the one instant tried, this host's "
            "tzdata gives the same answer as the bundled copy)")


def main():
    seed = int(sys.argv[1]) if len(sys.argv) > 1 else 0
    rng = random.Random(seed)

    drawn = zones_both_sides_know()
    rng.shuffle(drawn)
    zones = NAMED + drawn[:28]
    zones = [zone for zone in zones if zone in available_timezones()]

    host_release, bundled_release = host_tzdata_release(), bundled_tzdata_release()
    excused = releases_differ(host_release, bundled_release)
    bad, releases = [], []
    compared = moved = old = refused = read_back = unsettled = named = moved_on = 0
    from_utc = 0

    for zone in zones:
        here = ZoneInfo(zone)
        modern = transitions(zone, rng, 12)
        ancient = old_instants(rng, 4)
        moments = modern + ancient
        rows = [when.isoformat().replace("+00:00", "Z") for when in moments]
        produced = run(rows, zone)
        if produced is None:
            bad.append((zone, "-", "the run failed", ""))
            continue
        named += agrees_when_named(rows, zone, "-l0", produced, bad)

        for when, wrote in zip(moments, produced):
            if wrote == "parse_err":
                # Refused, which the help says happens where the zone's offset
                # is not whole minutes.  Counted rather than judged: what the
                # offset was is the database's word, and before the window the
                # two databases do not share one.
                refused += 1
                continue

            if not offset_is_whole_minutes(wrote):
                bad.append((zone, rows[moments.index(when)], wrote,
                            "offset is not whole minutes, which RFC3339 "
                            "cannot express"))
                continue

            try:
                back = datetime.fromisoformat(wrote)
            except ValueError:
                bad.append((zone, when.isoformat(), wrote, "unreadable"))
                continue

            # Held at any date: the moment is the record's, not a database's.
            if back != when:
                bad.append((zone, when.isoformat(), wrote,
                            f"instant moved, {back.isoformat()} != "
                            f"{when.isoformat()}"))
                continue
            moved += 1

            if when.year < FIRST_COMPARABLE_YEAR:
                old += 1
                continue

            # And in the window, the clock reading itself.
            want = when.astimezone(here)
            if back.utcoffset() != want.utcoffset():
                found = (zone, when.isoformat(), wrote,
                         f"offset {back.utcoffset()} where this host's "
                         f"tzdata says {want.utcoffset()}")
                (releases if excused else bad).append(found)
                continue
            if back.replace(tzinfo=None) != want.replace(tzinfo=None):
                bad.append((zone, when.isoformat(), wrote,
                            f"clock reads {back.replace(tzinfo=None)} where "
                            f"Python reads {want.replace(tzinfo=None)}"))
                continue
            compared += 1

        # -t with local: the same zone, asked the other way round, from a
        # wall-clock reading to the offset it was on. The readings walk the
        # clock back in half hours from each instant picked, which crosses
        # each change: the pick after it is no more than 13 hours on, so some
        # land inside the hour skipped or repeated.
        readings = []
        for when in modern:
            clock = when.astimezone(here).replace(tzinfo=None)
            readings += [clock - timedelta(minutes=30 * k) for k in range(27)]
        readings = [r for r in readings if r.year >= FIRST_COMPARABLE_YEAR]
        clocks = [twelve_hour(r) for r in readings]
        produced = run(clocks, zone, "-t0,local")
        if produced is None:
            bad.append((zone, "-", "the -t run failed", ""))
            continue
        named += agrees_when_named(clocks, zone, "-t0", produced, bad)
        moved_on += same_instant_in_utc(clocks, readings, here, zone, produced, bad)
        from_utc += written_on_zone(clocks, readings, here, zone, bad, releases if excused else bad)
        for reading, wrote in zip(readings, produced):
            want = settled_offset(reading, here)
            shown = f"-t {twelve_hour(reading)}"
            if want is None or want.total_seconds() % 60:
                if wrote != "parse_err":
                    found = (zone, shown, wrote, "Python's rules settle no "
                             "one whole-minute offset for this reading")
                    (releases if excused else bad).append(found)
                else:
                    unsettled += 1
                continue
            if wrote == "parse_err":
                found = (zone, shown, wrote, f"Python's rules say {want}")
                (releases if excused else bad).append(found)
                continue
            back = datetime.fromisoformat(wrote)
            if back.replace(tzinfo=None) != reading:
                bad.append((zone, shown, wrote, "the clock reading moved"))
            elif back.utcoffset() != want:
                found = (zone, shown, wrote, f"offset {back.utcoffset()} "
                         f"where this host's tzdata says {want}")
                (releases if excused else bad).append(found)
            else:
                read_back += 1

    source = which_database(bad)

    print(f"local: seed {seed}, {len(zones)} zones, {moved} instants preserved "
          f"({old} of them before {FIRST_COMPARABLE_YEAR}), {compared} clock "
          f"readings against Python, {refused} refused for a sub-minute "
          f"offset, {read_back} 12-hour readings placed as Python places "
          f"them and {unsettled} refused in a gap or fold, {named} rows "
          f"written the same with the zone named, {moved_on} written on UTC "
          f"naming the same instant, {from_utc} read on UTC and written as "
          f"Python writes them, {len(bad)} "
          f"divergences; rules read from {source}")
    if releases:
        print(f"local: {len(releases)} offsets differ because the releases do, "
              f"not because of csvdt: this host has tzdata {host_release}, "
              f"csvdt bundles {bundled_release}")
        for zone, source, wrote, why in releases[:RELEASE_DIFFERENCES_SHOWN]:
            print(f"   {zone} {source} -> {wrote}: {why}")
    for zone, source, wrote, why in bad[:20]:
        print(f"   {zone} {source} -> {wrote}: {why}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
