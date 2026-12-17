"""Every conversion must name the same instant another library reads.

Instants, not text: how csvdt chooses to write a timestamp is its own
business, but the moment it names is not. So the input is parsed by Python,
the output is parsed by Python, and the two must be the same point in time.
That leaves formatting free to differ and holds the meaning exactly, which
is the only comparison worth making across two implementations.

-d is checked separately in durations.py, where Python's timedelta is too
coarse to referee and the arithmetic has to be done in integers.
"""
import calendar, csv, io, random, sys
from datetime import datetime, timedelta, timezone

import harness


# -12:00 to +14:00 is what real zones use and what -o will write; a file may
# carry anything up to a whole day either way, and reading one is exact
# arithmetic, so those are here too.
OFFSETS = ["Z", "z", "+00:00", "-00:00", "+02:00", "-05:00", "+05:30",
           "+14:00", "-12:00", "+0200", "-0530", "+13:45", "-09:30",
           "+15:00", "+23:59", "-23:59", "-18:00"]


def reference(text):
    try:
        return datetime.fromisoformat(text)
    except ValueError:
        return None


def representable_in_utc(when):
    """Whether the instant can be written as RFC3339 once moved to UTC.

    A conversion can cross the year boundary without moving the instant:
    0001-01-01T00:00:00+05:30 is year 0000 in UTC and 9999-12-31T23:59:59-05:00
    is year 10000, and neither is a year RFC3339's four digits can hold. csvdt
    writes parse_err there rather than ISO 8601's expanded form, which is a
    different format wearing the same shape.

    Python's own datetime stops at the same two ends, so it raises here on
    exactly the values csvdt refuses, which is what makes it a reference for
    this and not merely a coincidence.
    """
    try:
        when.astimezone(timezone.utc)
    except (OverflowError, OSError, ValueError):
        return False
    return True


compared = 0   # how many produced rows were read back, summed over runs


def column(args, values):
    """Run one value per row and return the produced rows, one per value.

    The check stops if csvdt exits with anything but 0 (all converted) or 1
    (none did), or answers with a different number of rows than it was given:
    a comparison over the rows that happen to be there says nothing.
    """
    global compared
    data = "".join(f"x,{v}\n" for v in values).encode()
    p = harness.run(args, data)
    rows = [next(csv.reader([line]))
            for line in p.stdout.decode().splitlines()]
    if p.returncode not in (0, 1) or len(rows) != len(values):
        harness.fail(f"timestamps: csvdt {' '.join(args)} exited "
                     f"{p.returncode} with {len(rows)} rows for "
                     f"{len(values)} values: "
                     f"{p.stderr.decode('utf-8', 'replace')[:200]}")
    compared += len(rows)
    return rows


def generate(rng):
    year = rng.choice([rng.randint(1, 9999), rng.randint(1970, 2035),
                       1, 9999, 1970, 2000, 1900])
    month = rng.randint(1, 12)
    day = rng.randint(1, calendar.monthrange(year, month)[1])
    fraction = rng.choice(["", "", "", ".5", ".500", ".123", ".999999",
                           ".123456789", ".0", ".000000001"])
    return (f"{year:04d}-{month:02d}-{day:02d}"
            # 'T' mostly, but the two forms the help says are also read: a
            # lower-case 't', and the space RFC3339 allows for readability.
            f"{rng.choice(['T'] * 8 + ['t', ' '])}"
            f"{rng.randint(0, 23):02d}:{rng.randint(0, 59):02d}:"
            f"{rng.randint(0, 59):02d}{fraction}{rng.choice(OFFSETS)}")


# Ways of writing AM and PM that -t/--twelve-hour's help says it reads, and
# what may stand between the time and them.
MERIDIEMS = ["{}M", "{}m", "{}.M.", "{}.m.", "{}.M", "{}.m"]
BEFORE_MERIDIEM = [" ", " ", "", "\u00a0", "\u202f"]


def generate_twelve_hour(rng, order="ymd", century=None):
    """A 12-hour value with its date in ORDER, in one of the spellings the help names,
    beside the same reading written as strptime's %I and %p expect, which is
    the reference: Python's own reading of the 12-hour clock, not this
    file's."""
    year = rng.choice([rng.randint(1, 9999), rng.randint(1970, 2035), 1, 9999])
    if century is not None:
        year = rng.choice([century, century + 99, rng.randint(century, century + 99)])
    month = rng.randint(1, 12)
    day = rng.randint(1, calendar.monthrange(year, month)[1])
    hour, minute, second = rng.randint(1, 12), rng.randint(0, 59), rng.randint(0, 59)
    half = rng.choice("AP")
    fraction = rng.choice(["", "", ".5", ".123", ".999999"])
    with_seconds = fraction or rng.random() < 0.5
    sep = rng.choice("/-.")
    fields = {"y": f"{year:04d}" if century is None else f"{year % 100:02d}", "m": rng.choice([f"{month:02d}", str(month)]),
              "d": rng.choice([f"{day:02d}", str(day)])}
    text = (sep.join(fields[f] for f in order) + " " * rng.randint(1, 3) +
            f"{rng.choice([f'{hour:02d}', str(hour)])}:{minute:02d}"
            + (f":{second:02d}{fraction}" if with_seconds else "")
            + rng.choice(BEFORE_MERIDIEM)
            + rng.choice(MERIDIEMS).format(rng.choice([half, half.lower()])))
    canonical = (f"{year:04d}-{month:02d}-{day:02d} {hour:02d}:{minute:02d}:"
                 f"{second if with_seconds else 0:02d}{fraction or '.0'} {half}M")
    return text, datetime.strptime(canonical, "%Y-%m-%d %I:%M:%S.%f %p")


# Values -t/--twelve-hour's help says are parse_err, one per rule.
TWELVE_HOUR_REFUSED = [
    "01/10/2026 1:30 AM", "10/01/2026 1:30 PM", "2026/01/10 0:30 AM",
    "2026/01/10 13:30 PM", "2026/01/10 1:30", "2026/01/10 13:30:00",
    "2026-01-10T01:30:00+01:00", "2026/02/29 1:30 AM",
]


def main():
    seed = int(sys.argv[1]) if len(sys.argv) > 1 else 0
    count = int(sys.argv[2]) if len(sys.argv) > 2 else 300
    rng = random.Random(seed)
    values = [generate(rng) for _ in range(count)]
    bad = []

    def note(kind, source, produced, why):
        bad.append(f"[{kind}] {source!r} -> {produced!r}: {why}")

    # -u: the instant must survive, and the offset must be +00:00.
    for source, row in zip(values, column(["-u1"], values)):
        want = reference(source)
        if want is None:
            continue
        if row[2] == "parse_err":
            # Not every value Python reads has a UTC form RFC3339 can write.
            if representable_in_utc(want):
                note("-u", source, "parse_err", "Python reads it")
        elif (got := reference(row[2])) is None:
            note("-u", source, row[2], "output unreadable")
        elif got != want:
            note("-u", source, row[2], f"instant moved: {want} != {got}")
        elif got.utcoffset() != timedelta(0):
            note("-u", source, row[2], "not UTC")

    # -o: the instant must survive a move to a named offset.
    for offset in ["+05:30", "-06:00", "Z", "+14:00", "-12:00"]:
        for source, row in zip(values, column([f"-o1,{offset}"], values)):
            want = reference(source)
            if want is None or row[2] == "parse_err":
                continue
            got = reference(row[2])
            if got is None:
                note(f"-o{offset}", source, row[2], "output unreadable")
            elif got != want:
                note(f"-o{offset}", source, row[2], f"instant moved: {want} != {got}")

    # -s: date and time-of-day, both read from the record's own offset.
    for source, row in zip(values, column(["-s1"], values)):
        want = reference(source)
        if want is None or row[2] == "parse_err":
            continue
        date = f"{want.year:04d}-{want.month:02d}-{want.day:02d}"
        clock = f"{want.hour:02d}:{want.minute:02d}:{want.second:02d}"
        if row[2] != date:
            note("-s", source, row[2], f"date != {date}")
        if row[3].split(" ")[0].split(".")[0] != clock:
            note("-s", source, row[3], f"time != {clock}")

    # -r: Unix epoch to RFC3339, across the documented range.
    epochs = [rng.randint(-62135596800, 253402300799) for _ in range(count)]
    epochs += [0, -1, 1, -62135596800, 253402300799]
    for epoch, row in zip(epochs, column(["-r1"], [str(e) for e in epochs])):
        want = datetime(1970, 1, 1, tzinfo=timezone.utc) + timedelta(seconds=epoch)
        if row[2] == "parse_err":
            note("-r", str(epoch), "parse_err", "inside the documented range")
        elif reference(row[2]) != want:
            note("-r", str(epoch), row[2], f"!= {want}")

    # -t: a 12-hour reading placed on a fixed offset is that reading on
    # that offset, as Python's strptime reads it.
    pairs = [generate_twelve_hour(rng) for _ in range(count)]
    texts = [text for text, _ in pairs] + TWELVE_HOUR_REFUSED
    for offset in ["Z", "+05:30", "-0600", "+14:00", "-12:00"]:
        sign = -1 if offset.startswith("-") else 1
        digits = offset.lstrip("+-").replace(":", "")
        zone = timezone(sign * timedelta(hours=int(digits[:2] or 0),
                                         minutes=int(digits[2:] or 0))
                        if offset != "Z" else timedelta(0))
        rows = column([f"-t1,{offset}"], texts)
        for (text, clock), row in zip(pairs, rows):
            want = clock.replace(tzinfo=zone)
            if row[2] == "parse_err":
                note(f"-t{offset}", text, "parse_err", "Python reads it")
            elif (got := reference(row[2])) is None:
                note(f"-t{offset}", text, row[2], "output unreadable")
            elif got != want or got.utcoffset() != want.utcoffset():
                note(f"-t{offset}", text, row[2], f"!= {want.isoformat()}")
        for text, row in zip(TWELVE_HOUR_REFUSED, rows[len(pairs):]):
            if row[2] != "parse_err":
                note(f"-t{offset}", text, row[2], "the help says parse_err")

    # -t --date-order: each order's own spelling is read as strptime reads
    # the same date, and a year-first value, which fits neither, is not.
    for order in ["mdy", "dmy"]:
        ordered = [generate_twelve_hour(rng, order) for _ in range(count)]
        rows = column(["-t1,Z", "--date-order", order],
                      [text for text, _ in ordered] + [text for text, _ in pairs[:20]])
        for (text, clock), row in zip(ordered, rows):
            want = clock.replace(tzinfo=timezone.utc)
            if row[2] == "parse_err" or reference(row[2]) != want:
                note(f"-t --date-order {order}", text, row[2], f"!= {want.isoformat()}")
        for (text, _), row in zip(pairs[:20], rows[len(ordered):]):
            if row[2] != "parse_err":
                note(f"-t --date-order {order}", text, row[2], "year-first, so parse_err")

    # -t --century: a two-digit year in the hundred named, in each order.
    for order, century in [("ymd", 2000), ("mdy", 1900), ("dmy", 2000)]:
        ordered = [generate_twelve_hour(rng, order, century) for _ in range(count)]
        rows = column(["-t1,Z", "--date-order", order, "--century", str(century)],
                      [text for text, _ in ordered])
        for (text, clock), row in zip(ordered, rows):
            want = clock.replace(tzinfo=timezone.utc)
            if row[2] == "parse_err" or reference(row[2]) != want:
                note(f"-t --century {century}", text, row[2], f"!= {want.isoformat()}")

    print(f"timestamp instants: seed {seed}, {count} values, {compared} rows "
          f"read back, {len(bad)} divergences")
    for line in bad[:8]:
        print(f"  {line}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
