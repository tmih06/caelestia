// Bounded iCalendar reader for the dashboard day view.
//
// Only VEVENT data is extracted. Unknown properties, VALARM blocks, VTIMEZONE
// definitions and unsupported recurrence features are ignored rather than
// guessed at; see the Calendar section in README.md for the supported subset.

const DAY_MS = 86400000;
const MAX_PERIODS = 50000;
const WEEKDAYS = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"];

function parse(text) {
    if (!text)
        return [];

    if (text.charCodeAt(0) === 0xfeff)
        text = text.slice(1);

    const lines = unfold(text.split(/\r\n|\n|\r/));
    const events = [];
    let props = null;
    let depth = 0;

    for (const line of lines) {
        if (!line)
            continue;

        const upper = line.toUpperCase();

        if (props === null) {
            if (upper.startsWith("BEGIN:VEVENT")) {
                props = {};
                depth = 0;
            }
            continue;
        }

        if (upper.startsWith("BEGIN:")) {
            depth++;
            continue;
        }

        if (upper.startsWith("END:")) {
            if (depth > 0) {
                depth--;
                continue;
            }
            if (upper === "END:VEVENT") {
                const event = finalizeEvent(props);
                if (event !== null)
                    events.push(event);
                props = null;
            }
            continue;
        }

        if (depth > 0)
            continue;

        const prop = parseProperty(line);
        if (prop !== null)
            applyProperty(props, prop);
    }

    return events;
}

function eventsForDate(events, date) {
    const start = startOfDay(date);
    const end = new Date(start.getFullYear(), start.getMonth(), start.getDate() + 1);
    const rangeStart = start.getTime();
    const rangeEnd = end.getTime();
    const out = [];
    const seen = {};

    for (const event of events) {
        forEachOccurrence(event, rangeStart, rangeEnd, (occStart, occEnd) => {
            const key = event.uid.length > 0 ? `${event.uid}|${occStart.getTime()}` : `${event.summary}|${occStart.getTime()}`;
            if (seen[key])
                return;
            seen[key] = true;
            out.push({
                uid: event.uid,
                summary: event.summary,
                location: event.location,
                description: event.description,
                start: occStart,
                end: occEnd,
                allDay: event.allDay
            });
        });
    }

    out.sort((a, b) => {
        const delta = a.start.getTime() - b.start.getTime();
        if (delta !== 0)
            return delta;
        if (a.allDay === b.allDay)
            return 0;
        return a.allDay ? -1 : 1;
    });

    return out;
}

function unfold(lines) {
    const out = [];

    for (let i = 0; i < lines.length; i++) {
        let line = lines[i];
        while (i + 1 < lines.length && (lines[i + 1].charAt(0) === " " || lines[i + 1].charAt(0) === "\t")) {
            line += lines[i + 1].slice(1);
            i++;
        }
        out.push(line);
    }

    return out;
}

function parseProperty(line) {
    const colon = line.indexOf(":");
    if (colon < 0)
        return null;

    const head = line.slice(0, colon);
    const value = line.slice(colon + 1);
    const parts = head.split(";");
    const params = {};

    for (let i = 1; i < parts.length; i++) {
        const eq = parts[i].indexOf("=");
        if (eq < 0)
            continue;
        params[parts[i].slice(0, eq).toUpperCase()] = parts[i].slice(eq + 1).replace(/^"|"$/g, "");
    }

    return {
        name: parts[0].toUpperCase(),
        params,
        value
    };
}

function applyProperty(props, prop) {
    switch (prop.name) {
    case "UID":
        props.uid = prop.value.trim();
        break;
    case "SUMMARY":
        props.summary = unescapeText(prop.value);
        break;
    case "LOCATION":
        props.location = unescapeText(prop.value);
        break;
    case "DESCRIPTION":
        props.description = unescapeText(prop.value);
        break;
    case "DTSTART":
        props.start = parseDateValue(prop.value, prop.params);
        break;
    case "DTEND":
        props.end = parseDateValue(prop.value, prop.params);
        break;
    case "DURATION": {
        const duration = parseDuration(prop.value);
        if (duration !== null)
            props.duration = duration;
        break;
    }
    case "RRULE":
        props.rrule = parseRRule(prop.value);
        break;
    case "EXDATE":
        props.exdates = (props.exdates || []).concat(parseDateList(prop.value, prop.params));
        break;
    case "RECURRENCE-ID":
        props.recurrenceId = prop.value;
        break;
    case "STATUS":
        props.status = prop.value.trim().toUpperCase();
        break;
    }
}

function finalizeEvent(props) {
    if (!props.start || props.recurrenceId !== undefined || props.status === "CANCELLED")
        return null;

    const start = props.start.date;
    let end;

    if (props.end)
        end = props.end.date;
    else if (props.duration !== undefined && props.duration !== null)
        end = new Date(start.getTime() + Math.max(0, props.duration));
    else if (props.start.allDay)
        end = addDays(start, 1);
    else
        end = new Date(start.getTime());

    if (end.getTime() < start.getTime())
        end = new Date(start.getTime());

    const durationMs = Math.max(0, end.getTime() - start.getTime());
    const allDayDays = props.start.allDay ? Math.max(0, dateDiffDays(start, end)) : 0;

    return {
        uid: props.uid || "",
        summary: props.summary || "",
        location: props.location || "",
        description: props.description || "",
        start,
        end,
        allDay: props.start.allDay,
        durationMs,
        allDayDays,
        rrule: props.rrule || null,
        exdates: props.exdates || []
    };
}

function parseDateValue(value, params) {
    const raw = String(value || "").trim();
    if (!raw)
        return null;

    const isDate = (params && params.VALUE === "DATE") || /^\d{8}$/.test(raw);
    const match = isDate ? /^(\d{4})(\d{2})(\d{2})$/.exec(raw) : /^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})(Z)?$/.exec(raw);
    if (!match)
        return null;

    const year = Number(match[1]);
    const month = Number(match[2]) - 1;
    const day = Number(match[3]);

    if (isDate)
        return { date: new Date(year, month, day), allDay: true };

    const hours = Number(match[4]);
    const minutes = Number(match[5]);
    const seconds = Number(match[6]);
    // TZID values other than UTC are read as local wall time. Converting
    // arbitrary IANA zones needs a tz database that QML's Date does not expose.
    const utc = match[7] === "Z" || (params && String(params.TZID || "").toUpperCase() === "UTC");
    const date = utc ? new Date(Date.UTC(year, month, day, hours, minutes, seconds)) : new Date(year, month, day, hours, minutes, seconds);

    return { date, allDay: false };
}

function parseDateList(value, params) {
    const out = [];

    for (const part of String(value).split(",")) {
        const parsed = parseDateValue(part, params);
        if (parsed !== null)
            out.push(parsed.date);
    }

    return out;
}

function parseDuration(value) {
    const match = /^([+-])?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$/i.exec(String(value).trim());
    if (!match)
        return null;

    const weeks = Number(match[2] || 0);
    const days = Number(match[3] || 0);
    const hours = Number(match[4] || 0);
    const minutes = Number(match[5] || 0);
    const seconds = Number(match[6] || 0);
    const ms = (((weeks * 7 + days) * 24 + hours) * 60 * 60 + minutes * 60 + seconds) * 1000;

    return match[1] === "-" ? -ms : ms;
}

function parseRRule(value) {
    const rule = {
        freq: "",
        interval: 1,
        count: 0,
        until: 0,
        byDay: [],
        byMonthDay: [],
        byMonth: []
    };

    for (const part of String(value).split(";")) {
        const eq = part.indexOf("=");
        if (eq < 0)
            continue;

        const key = part.slice(0, eq).toUpperCase();
        const val = part.slice(eq + 1);

        switch (key) {
        case "FREQ":
            rule.freq = val.toUpperCase();
            break;
        case "INTERVAL":
            rule.interval = Math.max(1, parseInt(val, 10) || 1);
            break;
        case "COUNT":
            rule.count = Math.max(0, parseInt(val, 10) || 0);
            break;
        case "UNTIL": {
            const parsed = parseDateValue(val, {});
            if (parsed !== null)
                rule.until = parsed.allDay ? endOfDay(parsed.date) : parsed.date.getTime();
            break;
        }
        case "BYDAY":
            rule.byDay = val.split(",").map(parseByDay).filter(entry => entry !== null);
            break;
        case "BYMONTHDAY":
            rule.byMonthDay = val.split(",").map(entry => parseInt(entry, 10)).filter(day => day !== 0 && !Number.isNaN(day));
            break;
        case "BYMONTH":
            rule.byMonth = val.split(",").map(entry => parseInt(entry, 10)).filter(month => month >= 1 && month <= 12);
            break;
        }
    }

    if (!/^(DAILY|WEEKLY|MONTHLY|YEARLY)$/.test(rule.freq))
        return null;

    return rule;
}

function parseByDay(value) {
    const match = /^([+-]?\d{1,2})?(SU|MO|TU|WE|TH|FR|SA)$/i.exec(String(value).trim());
    if (!match)
        return null;

    return {
        ordinal: match[1] ? parseInt(match[1], 10) : 0,
        weekday: WEEKDAYS.indexOf(match[2].toUpperCase())
    };
}

function forEachOccurrence(event, rangeStart, rangeEnd, emit) {
    if (!event.rrule) {
        if (intersects(event.start, event.end, rangeStart, rangeEnd))
            emit(event.start, event.end);
        return;
    }

    const rule = event.rrule;
    const countLimit = rule.count;
    let generated = 0;
    let period = 0;

    while (period < MAX_PERIODS) {
        const dates = periodDates(event, period);

        for (const start of dates) {
            if (start.getTime() < event.start.getTime())
                continue;

            if (rule.until > 0 && start.getTime() > rule.until)
                return;

            generated++;
            if (countLimit > 0 && generated > countLimit)
                return;

            if (start.getTime() >= rangeEnd)
                return;

            const end = occurrenceEnd(event, start);
            if (intersects(start, end, rangeStart, rangeEnd) && !isExcluded(event, start))
                emit(start, end);
        }

        period++;

        const anchor = periodAnchor(event, period);
        if (anchor !== null && anchor.getTime() >= rangeEnd)
            return;
    }
}

function periodDates(event, period) {
    const rule = event.rrule;
    const time = timeParts(event.start);
    const interval = rule.interval;

    switch (rule.freq) {
    case "DAILY": {
        const date = addDays(event.start, period * interval);
        if (rule.byMonth.length > 0 && rule.byMonth.indexOf(date.getMonth() + 1) < 0)
            return [];
        if (rule.byDay.length > 0) {
            const weekdays = uniqueWeekdays(rule.byDay.map(entry => entry.weekday));
            if (weekdays.indexOf(date.getDay()) < 0)
                return [];
        }
        return [withTime(date, time)];
    }
    case "WEEKLY": {
        const week = addDays(startOfWeek(event.start), period * 7 * interval);
        const weekdays = rule.byDay.length > 0 ? uniqueWeekdays(rule.byDay.map(entry => entry.weekday)) : [event.start.getDay()];
        const out = [];

        for (const weekday of weekdays) {
            const offset = (weekday + 6) % 7;
            const date = withTime(addDays(week, offset), time);
            if (rule.byMonth.length > 0 && rule.byMonth.indexOf(date.getMonth() + 1) < 0)
                continue;
            out.push(date);
        }

        out.sort((a, b) => a.getTime() - b.getTime());
        return out;
    }
    case "MONTHLY": {
        const index = event.start.getFullYear() * 12 + event.start.getMonth() + period * interval;
        const year = Math.floor(index / 12);
        const month = index % 12;
        return monthDates(event, year, month, time);
    }
    case "YEARLY": {
        const year = event.start.getFullYear() + period * interval;
        const months = rule.byMonth.length > 0 ? rule.byMonth : [event.start.getMonth() + 1];
        const out = [];

        for (const month of months) {
            const dates = monthDates(event, year, month - 1, time);
            for (const date of dates)
                out.push(date);
        }

        out.sort((a, b) => a.getTime() - b.getTime());
        return out;
    }
    default:
        return [];
    }
}

function monthDates(event, year, month, time) {
    const rule = event.rrule;

    if (rule.byMonth.length > 0 && rule.byMonth.indexOf(month + 1) < 0)
        return [];

    const dimension = daysInMonth(year, month);
    let days = [];

    if (rule.byMonthDay.length > 0) {
        for (const value of rule.byMonthDay) {
            const day = value > 0 ? value : dimension + value + 1;
            if (day >= 1 && day <= dimension)
                days.push(day);
        }
        if (rule.byDay.length > 0) {
            const weekdays = uniqueWeekdays(rule.byDay.map(entry => entry.weekday));
            days = days.filter(day => weekdays.indexOf(new Date(year, month, day).getDay()) >= 0);
        }
    } else if (rule.byDay.length > 0) {
        for (const entry of rule.byDay) {
            if (entry.ordinal === 0) {
                for (let day = 1; day <= dimension; day++) {
                    if (new Date(year, month, day).getDay() === entry.weekday)
                        days.push(day);
                }
            } else {
                const matches = [];
                for (let day = 1; day <= dimension; day++) {
                    if (new Date(year, month, day).getDay() === entry.weekday)
                        matches.push(day);
                }
                const target = entry.ordinal > 0 ? entry.ordinal - 1 : matches.length + entry.ordinal;
                if (target >= 0 && target < matches.length)
                    days.push(matches[target]);
            }
        }
    } else {
        const day = event.start.getDate();
        if (day <= dimension)
            days.push(day);
    }

    days = uniqueNumbers(days).sort((a, b) => a - b);

    return days.map(day => new Date(year, month, day, time.hours, time.minutes, time.seconds, time.ms));
}

function periodAnchor(event, period) {
    const interval = event.rrule.interval;

    switch (event.rrule.freq) {
    case "DAILY":
        return startOfDay(addDays(event.start, period * interval));
    case "WEEKLY":
        return addDays(startOfWeek(event.start), period * 7 * interval);
    case "MONTHLY": {
        const index = event.start.getFullYear() * 12 + event.start.getMonth() + period * interval;
        return new Date(Math.floor(index / 12), index % 12, 1);
    }
    case "YEARLY":
        return new Date(event.start.getFullYear() + period * interval, 0, 1);
    default:
        return null;
    }
}

function occurrenceEnd(event, start) {
    if (event.allDay)
        return addDays(start, event.allDayDays);
    return new Date(start.getTime() + event.durationMs);
}

function isExcluded(event, start) {
    if (event.exdates.length === 0)
        return false;

    if (event.allDay) {
        const key = dayKey(start);
        return event.exdates.some(date => dayKey(date) === key);
    }

    const time = start.getTime();
    return event.exdates.some(date => date.getTime() === time);
}

function startOfDay(date) {
    return new Date(date.getFullYear(), date.getMonth(), date.getDate());
}

function endOfDay(date) {
    return new Date(date.getFullYear(), date.getMonth(), date.getDate(), 23, 59, 59, 999).getTime();
}

function dayKey(date) {
    return date.getFullYear() * 10000 + (date.getMonth() + 1) * 100 + date.getDate();
}

function addDays(date, days) {
    return new Date(date.getFullYear(), date.getMonth(), date.getDate() + days, date.getHours(), date.getMinutes(), date.getSeconds(), date.getMilliseconds());
}

function startOfWeek(date) {
    const day = startOfDay(date);
    const offset = (day.getDay() + 6) % 7;
    return new Date(day.getFullYear(), day.getMonth(), day.getDate() - offset);
}

function withTime(date, time) {
    return new Date(date.getFullYear(), date.getMonth(), date.getDate(), time.hours, time.minutes, time.seconds, time.ms);
}

function timeParts(date) {
    return {
        hours: date.getHours(),
        minutes: date.getMinutes(),
        seconds: date.getSeconds(),
        ms: date.getMilliseconds()
    };
}

function daysInMonth(year, month) {
    return new Date(year, month + 1, 0).getDate();
}

function dateDiffDays(start, end) {
    const a = Date.UTC(start.getFullYear(), start.getMonth(), start.getDate());
    const b = Date.UTC(end.getFullYear(), end.getMonth(), end.getDate());
    return Math.round((b - a) / DAY_MS);
}

function intersects(start, end, rangeStart, rangeEnd) {
    const startMs = start.getTime();
    const endMs = end.getTime();
    return startMs < rangeEnd && (endMs > rangeStart || (endMs === startMs && startMs >= rangeStart));
}

function uniqueWeekdays(values) {
    const out = [];
    for (const value of values) {
        if (out.indexOf(value) < 0)
            out.push(value);
    }
    return out;
}

function uniqueNumbers(values) {
    const out = [];
    for (const value of values) {
        if (out.indexOf(value) < 0)
            out.push(value);
    }
    return out;
}

function unescapeText(value) {
    return value.replace(/\\(.)/g, (match, char) => char === "n" || char === "N" ? "\n" : char);
}

// Node.js can load this file for parser probes; QML has no `module` binding.
if (typeof module !== "undefined" && module.exports) {
    module.exports = {
        parse,
        eventsForDate,
        startOfDay,
        dayKey
    };
}
