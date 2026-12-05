//! CPU, GPU and memory readings for the embedder's stats lines.

use std::fs;

/// Usage counters at the previous reading, to report what changed since.
#[derive(Default)]
pub struct Usage {
    gpu_busy: u64,
    gpu_total: u64,
    cpu_ms: f64,
}

pub struct Reading {
    /// Percent of the span, or -1 when there is no earlier reading.
    pub gpu_pct: f64,
    /// Percent of one core over the span, or -1 when there is no earlier reading.
    pub cpu_pct: f64,
    pub pss_mb: f64,
    pub gpu_mb: f64,
}

impl Usage {
    pub fn read(&mut self, span: f64) -> Reading {
        let (busy, total) = gpu_time().unwrap_or((0, 0));
        let gpu_pct = if total > self.gpu_total && self.gpu_total > 0 && busy >= self.gpu_busy {
            100.0 * (busy - self.gpu_busy) as f64 / (total - self.gpu_total) as f64
        } else {
            -1.0
        };
        self.gpu_busy = busy;
        self.gpu_total = total;
        let cpu = cpu_ms();
        let cpu_pct = if self.cpu_ms > 0.0 && span > 0.0 { (cpu - self.cpu_ms) / (span * 10.0) } else { -1.0 };
        self.cpu_ms = cpu;
        let (pss_mb, gpu_mb) = memory();
        Reading { gpu_pct, cpu_pct, pss_mb, gpu_mb }
    }
}

/// Mali busy and total time from the kbase driver, as Oriel's bench reads it.
fn gpu_time() -> Option<(u64, u64)> {
    let text = fs::read_to_string("/sys/kernel/debug/mali0/dvfs_utilization").ok()?;
    let mut words = text.split_whitespace();
    let mut field = |name: &str| {
        (words.next()? == name).then_some(())?;
        words.next()?.parse::<u64>().ok()
    };
    let busy = field("busy_time:")?;
    let idle = field("idle_time:")?;
    Some((busy, busy + idle))
}

/// User and system CPU time of this process.
fn cpu_ms() -> f64 {
    let Ok(stat) = fs::read_to_string("/proc/self/stat") else { return 0.0 };
    // Fields after the parenthesised command name, from the state onwards.
    let Some((_, rest)) = stat.rsplit_once(')') else { return 0.0 };
    let fields: Vec<&str> = rest.split_whitespace().collect();
    let ticks = |i: usize| fields.get(i).and_then(|f| f.parse::<u64>().ok()).unwrap_or(0);
    let hz = unsafe { libc::sysconf(libc::_SC_CLK_TCK) } as f64;
    (ticks(11) + ticks(12)) as f64 * 1000.0 / hz
}

/// Proportional memory, and GPU memory from the Mali driver's per-process table.
fn memory() -> (f64, f64) {
    let pss = fs::read_to_string("/proc/self/smaps_rollup")
        .ok()
        .and_then(|text| {
            let line = text.lines().find(|line| line.starts_with("Pss:"))?;
            line[4..].split_whitespace().next()?.parse::<f64>().ok()
        })
        .map_or(0.0, |kb| kb / 1024.0);
    let pid = std::process::id().to_string();
    let gpu = fs::read_to_string("/sys/kernel/debug/mali0/gpu_memory")
        .map(|text| {
            text.lines()
                .filter_map(|line| {
                    let mut words = line.split_whitespace();
                    let _name = words.next()?;
                    (words.next()? == pid).then_some(())?;
                    words.next()?.parse::<u64>().ok()
                })
                .map(|pages| pages as f64 * 4096.0 / 1048576.0)
                .sum()
        })
        .unwrap_or(0.0);
    (pss, gpu)
}
