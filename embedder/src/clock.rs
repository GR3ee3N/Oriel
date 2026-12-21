//! The time each frame's animations are drawn for.
//!
//! Frames start when Kodi's `drawn` replies arrive, which vary by some
//! milliseconds, but the TV shows them whole refreshes apart. Stepping the
//! time by whole refreshes moves an animation as evenly as it's shown.

/// Times start this many refreshes in the past, since the engine holds back a
/// frame whose time is still to come.
const HEAD_START: u64 = 2;

pub struct FrameClock {
    period: u64,
    /// Time given to the previous frame, and when it started.
    last: u64,
    started: u64,
    /// Frames started since nothing was in flight.
    run: u32,
    /// How far the times trail the clock during this run.
    lag: u64,
}

impl FrameClock {
    pub fn new() -> FrameClock {
        FrameClock { period: refresh_ns(), last: 0, started: 0, run: 0, lag: 0 }
    }

    pub fn period(&self) -> u64 {
        self.period
    }

    /// The time for a frame starting at `now`; `idle` when no other frame is
    /// in flight. Never later than `now` nor earlier than the previous time.
    pub fn next(&mut self, now: u64, idle: bool) -> u64 {
        if idle {
            self.period = refresh_ns();
            self.run = 0;
        }
        let period = self.period;
        let refreshes = |ns: u64| (ns + period / 2) / period;
        let time = match self.run {
            0 => (self.last + period).max(now.saturating_sub(HEAD_START * period)),
            // The second frame starts right after the first and is shown one
            // refresh later.
            1 => self.last + refreshes(now - self.started).max(1) * period,
            // The third waits for the first to be drawn, one refresh more than
            // the frames are apart. Later ones start once per drawn frame.
            2 => self.last + refreshes(now - self.started).saturating_sub(1).max(1) * period,
            _ => {
                let due = now.saturating_sub(self.lag);
                let time = self.last + refreshes(due.saturating_sub(self.last)).max(1) * period;
                // Follow the display when its refresh isn't exactly the period.
                let limit = (period / 50) as i64;
                let drift = ((due as i64 - time as i64) / 32).clamp(-limit, limit);
                time.saturating_add_signed(drift)
            }
        }
        .min(now)
        .max(self.last);
        if self.run == 2 {
            self.lag = now - time;
        }
        self.run = self.run.saturating_add(1);
        self.last = time;
        self.started = now;
        time
    }
}

/// Nanoseconds between refreshes in the output mode, such as "2160p60hz" or
/// "1080p23hz"; 60 Hz when it's unknown.
fn refresh_ns() -> u64 {
    let mode = std::fs::read_to_string("/sys/class/display/mode").unwrap_or_default();
    period_of(&mode).unwrap_or(16_666_667)
}

fn period_of(mode: &str) -> Option<u64> {
    let name = &mode[..mode.find("hz")?];
    let digits = name.trim_end_matches(|c: char| c.is_ascii_digit()).len();
    let hz: u64 = name[digits..].parse().ok()?;
    match hz {
        // 24000/1001 and its relatives are named by the whole number below.
        23 | 29 | 59 | 119 => Some(1_001_000_000 / (hz + 1)),
        24..=240 => Some(1_000_000_000 / hz),
        _ => None,
    }
}
