//! The zone -l/--local converts into: one named on the command line, or
//! else from TZ or from the system.

use std::error::Error;
use jiff::tz::TimeZone;
use crate::shown::shown;

/// Whether a TZ value spells POSIX rules rather than naming a zone. POSIX
/// writes an abbreviation of three or more letters, or a bracketed form like
/// "<+04>", followed immediately by its offset: "EST5EDT,M3.2.0,M11.1.0",
/// "UTC+3", "GMT0BST,M3.5.0/1,M10.5.0". A zone name never carries a digit or a
/// sign in that position, which is what separates rules from a misspelt name.
pub(crate) fn is_posix_tz_rule(value: &str) -> bool {
    let after_abbreviation = if let Some(bracketed) = value.strip_prefix('<') {
        match bracketed.find('>') {
            Some(end) => &bracketed[end + 1..],
            None => return false,
        }
    } else {
        let letters = value.chars().take_while(char::is_ascii_alphabetic).count();
        if letters < 3 {
            return false;
        }
        &value[letters..]
    };
    matches!(after_abbreviation.chars().next(), Some('+' | '-' | '0'..='9'))
}

/// The zone NAME names in the IANA database bundled with the binary, or None.
///
/// The name must be spelt exactly as the database spells it. jiff's lookup
/// folds case, so america/new_york would find America/New_York, but zone
/// names are case-sensitive everywhere TZ is read, and a name in the wrong
/// case is a misspelling, refused like any other.
pub(crate) fn bundled_zone(name: &str) -> Option<TimeZone> {
    let zone = jiff::tz::db().get(name).ok()?;
    (zone.iana_name() == Some(name)).then_some(zone)
}

/// The zone NAME names, for OPTION, which gives it on the command line. ALSO
/// ends a refusal with whatever else the option takes in place of a zone,
/// starting with the full stop that closes the sentence before it; empty
/// when there is nothing else.
///
/// Only a name spelt exactly as the bundled IANA database spells it is
/// taken. A name that is not one is refused, never matched to the nearest
/// zone, since a guessed zone gives a plausible timestamp on the wrong clock.
/// The refusal suggests the full name when exactly one zone fits what was
/// given: the same name in another case, or a place, such as Helsinki or
/// "new york", that ends exactly one zone's name.
pub(crate) fn named_zone(option: &str, name: &str, also: &str) -> Result<TimeZone, Box<dyn Error>> {
    if let Some(zone) = bundled_zone(name) {
        return Ok(zone);
    }
    let spelling = if name.trim().eq_ignore_ascii_case("local") {
        format!("'{option}' with a column alone, as in -l0, uses the local zone.")
    } else if is_offset_after_gmt(name) {
        "The Etc/GMT zones turn the sign round, Etc/GMT+2 being two hours behind UTC, so a \
         fixed offset is better given as one, like +02:00, to -o/--offset or to -t/--twelve-hour."
            .to_string()
    } else {
        match zone_suggestion(name) {
            Some(full) => format!("Did you mean {full}? A zone is named in full, as the database spells it."),
            None => "A zone is named in full, as the database spells it, like Europe/Helsinki.".to_string(),
        }
    };
    Err(Box::new(std::io::Error::new(std::io::ErrorKind::InvalidData, format!(
        "'{option}' names the zone \"{}\", which is not in the IANA database \
         built into this binary (tzdata {}). {spelling} Check the spelling, or \
         use a newer build if the zone is newer than this one{also}",
        shown(name), jiff_tzdb::VERSION))))
}

/// Whether NAME is GMT or UTC followed by a sign and a digit, in any case,
/// with or without "Etc/" before it: an offset written as a zone name, such
/// as GMT+2. The Etc/GMT zone of that name has the opposite sign, so it is
/// never suggested for one.
fn is_offset_after_gmt(name: &str) -> bool {
    let name = name.trim();
    let name = match name.get(..4) {
        Some(area) if area.eq_ignore_ascii_case("etc/") => &name[4..],
        _ => name,
    };
    let Some((base, rest)) = name.split_at_checked(3) else {
        return false;
    };
    let mut rest = rest.chars();
    (base.eq_ignore_ascii_case("gmt") || base.eq_ignore_ascii_case("utc"))
        && matches!(rest.next(), Some('+' | '-'))
        && rest.next().is_some_and(|digit| digit.is_ascii_digit())
}

/// The one zone NAME could have meant, if exactly one fits: the zone of
/// that name in any case, else the zone whose last part is NAME, ignoring
/// case and reading a space as the underscore zone names use.
fn zone_suggestion(name: &str) -> Option<String> {
    let wanted = name.trim().replace(' ', "_");
    if wanted.is_empty() {
        return None;
    }
    let names: Vec<String> = jiff::tz::db().available().map(|zone| zone.to_string()).collect();
    let only = |fits: &dyn Fn(&str) -> bool| -> Option<String> {
        let mut found = names.iter().filter(|zone| fits(zone));
        match (found.next(), found.next()) {
            (Some(zone), None) => Some(zone.clone()),
            _ => None,
        }
    };
    only(&|zone| zone.eq_ignore_ascii_case(&wanted)).or_else(|| only(&|zone| {
        zone.rsplit('/').next().is_some_and(|place| place.eq_ignore_ascii_case(&wanted))
    }))
}

/// Resolves the local zone, from TZ or from the platform, once at startup
/// rather than per row, for OPTION, which a refusal names: --local, or
/// --twelve-hour given the word local.
///
/// A zone name is looked up in the IANA database bundled with the binary
/// (jiff-tzdb) instead of read from the host's tzdata files. That keeps a
/// conversion reproducible: the same input gives the same output on any
/// machine, whatever tzdata the operating system happens to carry, which
/// matters when the result may be relied on as evidence.
///
/// TZ may also hold POSIX rules, read by jiff, or on Unix the path of a zone
/// file, read from that file. Anything else is refused, because otherwise a
/// misspelt zone would fall through to UTC and `-l` would report +00:00 as
/// though it were the zone that was meant. That is the same quiet mistake
/// `-o` refuses, and it is worse here, since a plausible timestamp carries no
/// sign of it.
pub(crate) fn local_timezone(option: &str) -> Result<TimeZone, Box<dyn Error>> {
    match std::env::var("TZ") {
        // A leading ':' is POSIX's implementation-defined form, e.g.
        // ":America/Chicago", stripped before the zone is looked up. Empty,
        // with or without the ':', TZ means UTC, as glibc reads it.
        Ok(value) => match value.strip_prefix(':').unwrap_or(&value) {
            "" => Ok(TimeZone::UTC),
            name => zone_from_tz(option, name, &value),
        },
        Err(_) => system_zone(option),
    }
}

/// The zone a TZ value stands for: NAME, which is the value SET with its
/// leading ':' gone. A refusal quotes what was set and names OPTION, the
/// option the zone was resolved for.
pub(crate) fn zone_from_tz(option: &str, name: &str, set: &str) -> Result<TimeZone, Box<dyn Error>> {
    let refusal = |message: String| -> Box<dyn Error> {
        Box::new(std::io::Error::new(std::io::ErrorKind::InvalidData, message))
    };
    if let Some(zone) = bundled_zone(name) {
        return Ok(zone);
    }
    // A path is glibc's other implementation-defined form, e.g.
    // TZ=:/usr/share/zoneinfo/Europe/Oslo. Honoured rather than refused,
    // since it is a real way to name a zone even though it is not a name,
    // and read from the file it names, which is what it asks for. A
    // mistyped path deserves the answer a mistyped name gets, and so does a
    // file that holds no zone. Windows takes its zone from the system rather
    // than from a file, as '--local's help says, so there the system's zone
    // is used, as it would be with TZ unset.
    if name.starts_with('/') {
        if !cfg!(unix) {
            return system_zone(option);
        }
        // A path that is there but names a device, a directory or a pipe is
        // refused too, and said to be what it is, so that nobody hunts for a
        // typo in a path that exists.
        return zone_file(name).map_err(|error| refusal(match error {
            ZoneFileError::Missing => format!(
                "TZ names the file '{}', which does not exist. '{option}' would \
                 otherwise have reported UTC as though it were the zone that \
                 file holds. Check the path, or set TZ to a zone name", shown(name)),
            ZoneFileError::NotRegular => format!(
                "TZ names '{}', which exists but is not a regular file, so it \
                 holds no zone. '{option}' would otherwise have reported UTC as \
                 though it were the zone that path holds. Check the path, or \
                 set TZ to a zone name", shown(name)),
            ZoneFileError::Unreadable(error) => format!(
                "TZ names the file '{}', which is not a zone file this build can \
                 read ({}). Check the path, or set TZ to a zone name", shown(name), shown(&error)),
        }));
    }
    if is_posix_tz_rule(name) {
        return TimeZone::posix(name).map_err(|error| refusal(format!(
            "TZ holds the POSIX rules '{}', which cannot be read ({}). Correct \
             the rules, name the zone instead, or use '--offset' for a fixed \
             offset", shown(name), shown(&error.to_string()))));
    }
    Err(refusal(format!(
        "TZ is set to '{}', which is not a zone in the IANA database built \
         into this binary (tzdata {}). '{option}' would otherwise have reported \
         UTC as though it were that zone. Check the spelling, or use a newer \
         build if the zone is newer than this one", shown(set), jiff_tzdb::VERSION)))
}

/// The zone the platform is configured for, when TZ is unset, resolved for
/// OPTION, which a refusal names.
///
/// The platform is asked for the zone's name, which is then looked up in the
/// bundled database like any other. A name the database does not know is
/// refused rather than answered from the host's own rules, which would
/// quietly use a different rule source for this one zone than for every
/// other. Blaming TZ for it would send the reader checking the spelling of a
/// variable they never set, and a configured zone cannot be misspelt, so the
/// likely cause named is the other one: a zone newer than this build.
///
/// A platform that will not name its zone leaves its zone file, on Unix
/// /etc/localtime, read as it stands; with none, UTC.
pub(crate) fn system_zone(option: &str) -> Result<TimeZone, Box<dyn Error>> {
    match iana_time_zone::get_timezone() {
        Ok(name) => bundled_zone(&name).ok_or_else(|| -> Box<dyn Error> {
            Box::new(std::io::Error::new(std::io::ErrorKind::InvalidData, format!(
                "this system is configured for the zone '{}', which is not in \
                 the IANA database built into this binary (tzdata {}). \
                 '{option}' would otherwise have reported UTC as though it were \
                 that zone. Use a newer build if the zone is newer than this \
                 one, or set TZ to a zone this build knows",
                shown(&name), jiff_tzdb::VERSION)))
        }),
        Err(_) if cfg!(unix) => Ok(zone_file("/etc/localtime").unwrap_or(TimeZone::UTC)),
        Err(_) => Ok(TimeZone::UTC),
    }
}

/// The most a zone file is read to. The largest in the IANA database is a
/// few kilobytes, so anything past this holds no zone.
pub(crate) const ZONE_FILE_LIMIT: u64 = 1 << 20;

/// Why a zone file could not be read.
#[derive(Debug)]
pub(crate) enum ZoneFileError {
    /// Nothing is at the path.
    Missing,
    /// What is at the path is a device, a directory or a pipe.
    NotRegular,
    /// The file could not be read, or holds no zone, for the reason given.
    Unreadable(String),
}

/// The zone held in the TZif file at PATH.
///
/// Anything but a regular file is refused before it is opened, since opening
/// some devices acts on them: a watchdog arms, a tape rewinds, a serial line
/// raises its signals. The file is asked again once open, so a path swapped
/// for something else between the two questions is refused before anything
/// is read from it, though by then it has been opened. Only a path the person
/// running csvdt set can be swapped that way. It is opened without waiting,
/// so a fifo at the path is refused rather than waited on for a writer, and
/// read to [`ZONE_FILE_LIMIT`] at most, so a file that grows without end, or
/// a large one, is refused rather than read whole into memory.
pub(crate) fn zone_file(path: &str) -> Result<TimeZone, ZoneFileError> {
    use std::io::Read;
    match std::fs::metadata(path) {
        Ok(about) if about.is_file() => {},
        Ok(_) => return Err(ZoneFileError::NotRegular),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Err(ZoneFileError::Missing),
        Err(error) => return Err(ZoneFileError::Unreadable(error.to_string())),
    }
    let mut options = std::fs::OpenOptions::new();
    options.read(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::custom_flags(&mut options, libc::O_NONBLOCK);
    let file = options.open(path).map_err(|error| match error.kind() {
        std::io::ErrorKind::NotFound => ZoneFileError::Missing,
        _ => ZoneFileError::Unreadable(error.to_string()),
    })?;
    match file.metadata() {
        Ok(about) if about.is_file() => {},
        Ok(_) => return Err(ZoneFileError::NotRegular),
        Err(error) => return Err(ZoneFileError::Unreadable(error.to_string())),
    }
    let mut bytes = Vec::new();
    file.take(ZONE_FILE_LIMIT + 1)
        .read_to_end(&mut bytes)
        .map_err(|error| ZoneFileError::Unreadable(error.to_string()))?;
    if bytes.len() as u64 > ZONE_FILE_LIMIT {
        return Err(ZoneFileError::Unreadable(format!(
            "it is larger than {} MiB, which no zone file is", ZONE_FILE_LIMIT >> 20)));
    }
    TimeZone::tzif(path, &bytes).map_err(|error| ZoneFileError::Unreadable(error.to_string()))
}
