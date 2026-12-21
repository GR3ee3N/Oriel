//! Run a Flutter app inside Kodi on CoreELEC through vfs.oriel.display.
//!
//!     oriel-app <bundle-dir> [engine flags...]
//!
//! <bundle-dir> holds flutter_assets/ and icudtl.dat, plus app.so for a
//! release (AOT) engine. Extra arguments go to the engine.
//!
//! Flutter renders with Impeller into GBM buffers at 1920x1080. Each buffer
//! goes to the display add-on as a dma-buf over the producer socket, and the
//! display add-on shows it in Kodi's window. GL fills a framebuffer from the
//! bottom row up while the display add-on reads from the top row down, and
//! Impeller ignores the embedder's surface transformation, so the app flips its
//! root itself. Impeller draws shapes into the buffers without antialiasing
//! of its own, so the buffers are multisampled; the GPU resolves the samples
//! into the GBM texture as it writes each tile out. SIGTERM ends the embedder.
//! Files the app writes, such as its saved settings, are readable only by
//! their owner.
//!
//! Environment:
//!   ORIEL_DRM_DEVICE    DRM node for GBM (default: first of renderD128, card0)
//!   ORIEL_BUFFERS       render buffers in rotation (default 4)
//!   ORIEL_ENGINE_FLAGS  engine flags separated by spaces, such as
//!                       `--vm-service-port=8181` for a profile build
//!   ORIEL_MSAA          samples per pixel for antialiased edges (default 4,
//!                       1 = off)
//!   ORIEL_STATS         seconds between stats lines (default 0 = off)
//!   ORIEL_DEV_LOG       set to 1 for buffer, scheduler, and visibility trace lines
//!   ORIEL_FRAME_LOG     file to write a line to for each frame Kodi draws:
//!                       `rendered sent drawn req fire present cont time`, the
//!                       CLOCK_MONOTONIC seconds for each pipeline stage,
//!                       whether the frame was requested while a prior frame
//!                       was still in flight (1) or after idle (0), and the
//!                       time its animations are drawn for

use std::cmp::Ordering;
use std::collections::{BinaryHeap, VecDeque};
use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::fmt;
use std::fs::File;
use std::io::{LineWriter, Write};
use std::os::fd::{AsRawFd, FromRawFd, IntoRawFd, OwnedFd};
use std::os::unix::ffi::OsStrExt;
use std::path::Path;
use std::ptr::{null, null_mut};
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicPtr, Ordering::SeqCst};
use std::sync::{Condvar, Mutex, MutexGuard, OnceLock};
use std::time::Duration;

use oriel_display_protocol::{self as protocol, Msg, kind};

macro_rules! say {
    ($($arg:tt)*) => { $crate::log_line(format_args!($($arg)*)) };
}

macro_rules! dev_say {
    ($($arg:tt)*) => {
        if $crate::dev_logging() {
            $crate::log_line(format_args!($($arg)*));
        }
    };
}

macro_rules! die {
    ($($arg:tt)*) => { $crate::die_with(format_args!($($arg)*)) };
}

mod clock;
mod flutter;
mod gl;
mod stats;

use clock::FrameClock;
use flutter as fl;
use gl::Handle;

const WIDTH: u32 = 1920;
const HEIGHT: u32 = 1080;
const MAX_BUFFERS: usize = 6;
const FRAME_NS: u64 = 16_666_667;
/// Time before an unanswered vsync or undrawn frame stops blocking new frames.
/// Long enough for 24 Hz playback (~42 ms/frame) and slow draws.
const WATCHDOG_NS: u64 = 200_000_000;
/// The add-on's exit status for a display that went away.
const DISPLAY_GONE: i32 = 4;

// ---------------------------------------------------------------- logging

static DEV_LOG: AtomicBool = AtomicBool::new(false);

fn dev_logging() -> bool {
    DEV_LOG.load(SeqCst)
}

fn now_ns() -> u64 {
    let mut ts = libc::timespec { tv_sec: 0, tv_nsec: 0 };
    unsafe { libc::clock_gettime(libc::CLOCK_MONOTONIC, &mut ts) };
    ts.tv_sec as u64 * 1_000_000_000 + ts.tv_nsec as u64
}

fn now_s() -> f64 {
    now_ns() as f64 / 1e9
}

/// Write one line to stderr in a single call, so lines from the engine's
/// threads never interleave.
fn write_line(line: String) {
    let _ = std::io::stderr().write_all(line.as_bytes());
}

fn log_line(args: fmt::Arguments) {
    write_line(format!("oriel-app: {args}\n"));
}

fn die_with(args: fmt::Arguments) -> ! {
    write_line(format!("oriel-app: {args}\n"));
    std::process::exit(1)
}

// ------------------------------------------------------------------ state

#[derive(Clone, Copy, PartialEq, Eq)]
enum Use {
    Free,
    Rendering,
    Queued,
    Submitted,
}

struct Buffer {
    id: u32,
    dmabuf: OwnedFd,
    stride: u32,
    offset: u32,
    modifier: u64,
    fbo: gl::GLuint,
    /// Signals when the GPU has finished the frame.
    fence: Handle,
    state: Use,
    /// The add-on holds an import of this buffer.
    imported: bool,
    needs_draw_reply: bool,
    req_at: f64,
    fire_at: f64,
    present_at: f64,
    continuous: bool,
    frame_time: f64,
    rendered_at: f64,
    sent_at: f64,
}

/// Counts since the last stats line.
#[derive(Default)]
struct Counts {
    since: f64,
    presented: u32,
    drawn: u32,
    waits: u32,
    latency_sum: f64,
    latency_max: f64,
    wait_ms: f64,
}

struct Shared {
    /// Created on the raster thread with the first frame.
    buffers: Vec<Buffer>,
    /// Per pixel in the render buffers; 1 without multisampling.
    samples: i32,
    rendering: Option<usize>,
    /// Presented frames whose GPU fence the submit thread waits for.
    queue: VecDeque<usize>,
    awaiting_draw: Option<usize>,
    /// GPU finished this frame while Kodi was drawing the preceding one.
    ready: Option<usize>,
    /// Frames presented but not yet drawn.
    undrawn: i32,
    /// Frames started by a vsync, not yet presented.
    open: i32,
    open_since: u64,
    started: bool,
    shown: bool,
    /// Vsync baton waiting for the previous frame to be drawn.
    baton: Option<isize>,
    baton_since: u64,
    baton_req_at: f64,
    baton_continuous: bool,
    last_vsync: u64,
    clock: FrameClock,
    /// Per-frame timing queued between fire_vsync and fbo_for_frame.
    pending_frames: VecDeque<(f64, f64, bool, f64)>,
    /// Platform tasks ordered by due time, FIFO within the same timestamp.
    tasks: TaskQueue,
    /// Platform message responses waiting for all in-flight frames to be drawn.
    drawn_waiters: Vec<*const fl::FlutterPlatformMessageResponseHandle>,
    counts: Counts,
    frame_log: Option<LineWriter<File>>,
}

struct ScheduledTask {
    target: u64,
    seq: u64,
    task: fl::FlutterTask,
}

impl PartialEq for ScheduledTask {
    fn eq(&self, other: &Self) -> bool {
        self.target == other.target && self.seq == other.seq
    }
}

impl Eq for ScheduledTask {}

impl PartialOrd for ScheduledTask {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl Ord for ScheduledTask {
    fn cmp(&self, other: &Self) -> Ordering {
        (other.target, other.seq).cmp(&(self.target, self.seq))
    }
}

#[derive(Default)]
struct TaskQueue {
    heap: BinaryHeap<ScheduledTask>,
    next_seq: u64,
}

impl TaskQueue {
    fn push(&mut self, task: fl::FlutterTask, target: u64) {
        let seq = self.next_seq;
        self.next_seq += 1;
        self.heap.push(ScheduledTask { target, seq, task });
    }

    fn pop_due(&mut self, now: u64) -> Option<fl::FlutterTask> {
        if self.heap.peek()?.target <= now { Some(self.heap.pop()?.task) } else { None }
    }

    fn next_timeout_ms(&self, now: u64) -> Option<i32> {
        let next = self.heap.peek()?.target;
        let wait_ms = next.saturating_sub(now) / 1_000_000;
        Some(wait_ms.min(i32::MAX as u64 - 1) as i32 + 1)
    }
}

// EGL syncs, GBM handles and Flutter tasks are valid on any thread.
unsafe impl Send for Shared {}

struct App {
    api: gl::Api,
    dpy: Handle,
    ctx: Handle,
    resource_ctx: Handle,
    gbm: Handle,
    engine: AtomicPtr<fl::_FlutterEngine>,
    main_thread: libc::pthread_t,
    producer: OwnedFd,
    /// Serialises multi-packet producer sends without holding `shared`.
    send_lock: Mutex<()>,
    nbuffers: usize,
    stats_every: f64,
    shared: Mutex<Shared>,
    /// A buffer became free.
    freed: Condvar,
    /// A frame joined the submit queue.
    queued: Condvar,
}

// The EGL display and contexts, and the GBM device, are valid on any thread.
unsafe impl Sync for App {}
unsafe impl Send for App {}

static APP: OnceLock<App> = OnceLock::new();
// Kept apart from APP for the signal handler.
static QUIT: AtomicBool = AtomicBool::new(false);
static WAKE: AtomicI32 = AtomicI32::new(-1);
static EXIT_CODE: AtomicI32 = AtomicI32::new(0);

fn app() -> &'static App {
    APP.get().expect("the embedder state is set before the engine runs")
}

impl App {
    fn lock(&self) -> MutexGuard<'_, Shared> {
        self.shared.lock().unwrap()
    }

    fn engine(&self) -> fl::FlutterEngine {
        self.engine.load(SeqCst)
    }
}

/// Wake the main loop for tasks and vsync. Safe in a signal handler.
fn wake_main() {
    let one: u64 = 1;
    unsafe { libc::write(WAKE.load(SeqCst), (&raw const one).cast(), 8) };
}

// ------------------------------------------------------- producer socket

fn connect_producer() -> OwnedFd {
    let fd = unsafe { libc::socket(libc::AF_UNIX, libc::SOCK_SEQPACKET | libc::SOCK_CLOEXEC, 0) };
    if fd < 0 {
        die!("socket: {}", std::io::Error::last_os_error());
    }
    let socket = unsafe { OwnedFd::from_raw_fd(fd) };
    let mut addr: libc::sockaddr_un = unsafe { std::mem::zeroed() };
    addr.sun_family = libc::AF_UNIX as libc::sa_family_t;
    // A leading NUL selects the Linux abstract socket namespace.
    for (i, b) in protocol::SOCKET.iter().enumerate() {
        addr.sun_path[i + 1] = *b as c_char;
    }
    let len = (std::mem::offset_of!(libc::sockaddr_un, sun_path) + 1 + protocol::SOCKET.len()) as libc::socklen_t;
    if unsafe { libc::connect(fd, (&raw const addr).cast(), len) } < 0 {
        die!(
            "connect {}: {} (is vfs.oriel.display enabled, and no other app running?)",
            String::from_utf8_lossy(protocol::SOCKET),
            std::io::Error::last_os_error()
        );
    }
    socket
}

fn send_msg(a: &App, msg: &Msg, fd: Option<c_int>) -> std::io::Result<()> {
    let bytes = msg.to_bytes();
    let mut iov = libc::iovec { iov_base: bytes.as_ptr().cast_mut().cast(), iov_len: bytes.len() };
    let mut control = [0u64; 4];
    let mut header: libc::msghdr = unsafe { std::mem::zeroed() };
    header.msg_iov = &mut iov;
    header.msg_iovlen = 1;
    if let Some(fd) = fd {
        let len = size_of::<c_int>() as u32;
        header.msg_control = control.as_mut_ptr().cast();
        header.msg_controllen = unsafe { libc::CMSG_SPACE(len) } as usize;
        unsafe {
            let c = libc::CMSG_FIRSTHDR(&header);
            (*c).cmsg_level = libc::SOL_SOCKET;
            (*c).cmsg_type = libc::SCM_RIGHTS;
            (*c).cmsg_len = libc::CMSG_LEN(len) as usize;
            libc::CMSG_DATA(c).cast::<c_int>().write_unaligned(fd);
        }
    }
    let sent = unsafe { libc::sendmsg(a.producer.as_raw_fd(), &header, libc::MSG_NOSIGNAL) };
    if sent != bytes.len() as isize {
        return Err(std::io::Error::last_os_error());
    }
    Ok(())
}

struct PendingSend {
    buffer: Option<(Msg, c_int)>,
    frame: Msg,
}

fn buffer_msg(b: &Buffer) -> Msg {
    let mut msg = Msg::new(kind::BUFFER, b.id);
    msg.width = WIDTH as i32;
    msg.height = HEIGHT as i32;
    msg.format = gl::GBM_FORMAT_ARGB8888;
    msg.planes = 1;
    msg.offsets[0] = b.offset;
    msg.strides[0] = b.stride;
    msg.modifier = b.modifier;
    msg
}

/// Send a prepared buffer/frame pair outside `app.shared`. If the display
/// socket closed, signal clean shutdown with DISPLAY_GONE instead of exiting.
fn send_ready(a: &App, pending: PendingSend) {
    let _guard = a.send_lock.lock().unwrap();
    let result = match pending.buffer {
        Some((msg, fd)) => send_msg(a, &msg, Some(fd)).and_then(|()| send_msg(a, &pending.frame, None)),
        None => send_msg(a, &pending.frame, None),
    };
    if let Err(e) = result {
        if matches!(e.kind(), std::io::ErrorKind::BrokenPipe | std::io::ErrorKind::ConnectionReset) {
            say!("producer socket closed");
            EXIT_CODE.store(DISPLAY_GONE, SeqCst);
        } else {
            say!("producer send: {e}");
            let _ = EXIT_CODE.compare_exchange(0, 1, SeqCst, SeqCst);
        }
        QUIT.store(true, SeqCst);
        wake_main();
    }
}

// ------------------------------------------------------------------ vsync
//
// Kodi draws the page once per display refresh and confirms each frame with
// `drawn`. Flutter starts a frame while at most one other is in flight, being
// rendered or waiting for Kodi, so one frame renders while Kodi shows the one
// before it.

const IN_FLIGHT: i32 = 2;

/// Start the frame a vsync request is waiting for. The engine may post tasks
/// from the call, so it runs without the lock.
fn fire_vsync<'a>(a: &'a App, mut g: MutexGuard<'a, Shared>) -> MutexGuard<'a, Shared> {
    let Some(baton) = g.baton.take() else { return g };
    let fire_at = now_s();
    let req_at = g.baton_req_at;
    let continuous = g.baton_continuous;
    if g.pending_frames.len() >= 4 {
        g.pending_frames.pop_front();
    }
    // The engine's clock is CLOCK_MONOTONIC too.
    let now = now_ns();
    let idle = g.open + g.undrawn == 0;
    let time = g.clock.next(now, idle);
    let period = g.clock.period();
    g.pending_frames.push_back((req_at, fire_at, continuous, time as f64 / 1e9));
    g.open += 1;
    g.open_since = now;
    g.last_vsync = now;
    drop(g);
    unsafe { fl::FlutterEngineOnVsync(a.engine(), baton, time, time + period) };
    a.lock()
}

unsafe extern "C" fn on_vsync_request(_: *mut c_void, baton: isize) {
    let mut g = app().lock();
    g.baton = Some(baton);
    g.baton_since = now_ns();
    g.baton_req_at = now_s();
    g.baton_continuous = g.open + g.undrawn > 0;
    drop(g);
    wake_main();
}

// -------------------------------------------------------- GL and buffers

fn make(a: &App, ctx: Handle) -> bool {
    unsafe { (a.api.eglMakeCurrent)(a.dpy, gl::NONE, gl::NONE, ctx) != 0 }
}

unsafe extern "C" fn make_current(_: *mut c_void) -> bool {
    make(app(), app().ctx)
}

unsafe extern "C" fn clear_current(_: *mut c_void) -> bool {
    make(app(), gl::NONE)
}

unsafe extern "C" fn make_resource_current(_: *mut c_void) -> bool {
    make(app(), app().resource_ctx)
}

unsafe extern "C" fn gl_proc(_: *mut c_void, name: *const c_char) -> *mut c_void {
    app().api.proc_address(name)
}

/// Allocate a GBM buffer and bind it to a new texture through an EGLImage.
fn create_gbm_texture(a: &App, id: u32) -> (Buffer, gl::GLuint) {
    let api = &a.api;
    unsafe {
        let bo = (api.gbm_bo_create)(a.gbm, WIDTH, HEIGHT, gl::GBM_FORMAT_ARGB8888, gl::GBM_BO_USE_RENDERING);
        if bo.is_null() {
            die!("gbm_bo_create failed");
        }
        let fd = (api.gbm_bo_get_fd)(bo);
        if fd < 0 {
            die!("gbm_bo_get_fd failed");
        }
        let stride = (api.gbm_bo_get_stride)(bo);
        let offset = api.gbm_bo_get_offset.map_or(0, |f| f(bo, 0));
        let modifier = api.gbm_bo_get_modifier.map_or(protocol::MODIFIER_INVALID, |f| f(bo));
        let mut attrs = vec![
            gl::EGL_WIDTH,
            WIDTH as i32,
            gl::EGL_HEIGHT,
            HEIGHT as i32,
            gl::EGL_LINUX_DRM_FOURCC_EXT,
            gl::GBM_FORMAT_ARGB8888 as i32,
            gl::EGL_DMA_BUF_PLANE0_FD_EXT,
            fd,
            gl::EGL_DMA_BUF_PLANE0_OFFSET_EXT,
            offset as i32,
            gl::EGL_DMA_BUF_PLANE0_PITCH_EXT,
            stride as i32,
        ];
        if modifier != protocol::MODIFIER_INVALID {
            attrs.extend([
                gl::EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT,
                modifier as u32 as i32,
                gl::EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT,
                (modifier >> 32) as u32 as i32,
            ]);
        }
        attrs.push(gl::EGL_NONE);
        let image = (api.eglCreateImageKHR)(a.dpy, gl::NONE, gl::EGL_LINUX_DMA_BUF_EXT, null_mut(), attrs.as_ptr());
        if image.is_null() {
            die!("eglCreateImage failed: {:#x}", (api.eglGetError)());
        }
        let mut tex = 0;
        (api.glGenTextures)(1, &mut tex);
        (api.glBindTexture)(gl::GL_TEXTURE_2D, tex);
        (api.glTexParameteri)(gl::GL_TEXTURE_2D, gl::GL_TEXTURE_MIN_FILTER, gl::GL_LINEAR);
        (api.glTexParameteri)(gl::GL_TEXTURE_2D, gl::GL_TEXTURE_MAG_FILTER, gl::GL_LINEAR);
        (api.glEGLImageTargetTexture2DOES)(gl::GL_TEXTURE_2D, image);
        let buffer = Buffer {
            id,
            dmabuf: OwnedFd::from_raw_fd(fd),
            stride,
            offset,
            modifier,
            fbo: 0,
            fence: gl::NONE,
            state: Use::Free,
            imported: false,
            needs_draw_reply: false,
            req_at: 0.0,
            fire_at: 0.0,
            present_at: 0.0,
            continuous: false,
            frame_time: 0.0,
            rendered_at: 0.0,
            sent_at: 0.0,
        };
        (buffer, tex)
    }
}

/// Create the render buffers on the raster thread: framebuffer objects belong
/// to the context that creates them.
fn create_buffers(a: &App, g: &mut Shared) {
    let api = &a.api;
    let multisample = match (api.glFramebufferTexture2DMultisampleEXT, api.glRenderbufferStorageMultisampleEXT) {
        (Some(texture), Some(storage)) => Some((texture, storage)),
        _ => None,
    };
    if g.samples > 1 {
        let extensions = api.string(gl::GL_EXTENSIONS);
        if multisample.is_none() || !extensions.split(' ').any(|e| e == "GL_EXT_multisampled_render_to_texture") {
            say!("no GL_EXT_multisampled_render_to_texture; edges stay jagged");
            g.samples = 1;
        } else {
            let mut most = 0;
            unsafe { (api.glGetIntegerv)(gl::GL_MAX_SAMPLES_EXT, &mut most) };
            g.samples = g.samples.min(most.max(1));
        }
    }
    dev_say!("{} samples per pixel", g.samples);
    let samples = g.samples;
    for i in 0..a.nbuffers {
        let (mut b, tex) = create_gbm_texture(a, i as u32 + 1);
        unsafe {
            (api.glGenFramebuffers)(1, &mut b.fbo);
            (api.glBindFramebuffer)(gl::GL_FRAMEBUFFER, b.fbo);
            // Impeller clips with the stencil buffer.
            let mut depth = 0;
            (api.glGenRenderbuffers)(1, &mut depth);
            (api.glBindRenderbuffer)(gl::GL_RENDERBUFFER, depth);
            match multisample {
                Some((texture, storage)) if samples > 1 => {
                    texture(gl::GL_FRAMEBUFFER, gl::GL_COLOR_ATTACHMENT0, gl::GL_TEXTURE_2D, tex, 0, samples);
                    storage(gl::GL_RENDERBUFFER, samples, gl::GL_DEPTH24_STENCIL8, WIDTH as i32, HEIGHT as i32);
                }
                _ => {
                    (api.glFramebufferTexture2D)(
                        gl::GL_FRAMEBUFFER,
                        gl::GL_COLOR_ATTACHMENT0,
                        gl::GL_TEXTURE_2D,
                        tex,
                        0,
                    );
                    (api.glRenderbufferStorage)(
                        gl::GL_RENDERBUFFER,
                        gl::GL_DEPTH24_STENCIL8,
                        WIDTH as i32,
                        HEIGHT as i32,
                    );
                }
            }
            (api.glFramebufferRenderbuffer)(
                gl::GL_FRAMEBUFFER,
                gl::GL_DEPTH_STENCIL_ATTACHMENT,
                gl::GL_RENDERBUFFER,
                depth,
            );
            let status = (api.glCheckFramebufferStatus)(gl::GL_FRAMEBUFFER);
            if status != gl::GL_FRAMEBUFFER_COMPLETE {
                die!("framebuffer {i} incomplete: {status:#x}");
            }
        }
        dev_say!("buffer {}: stride {} offset {} modifier {:#x}", b.id, b.stride, b.offset, b.modifier);
        g.buffers.push(b);
    }
    unsafe { (api.glBindFramebuffer)(gl::GL_FRAMEBUFFER, 0) };
}

unsafe extern "C" fn fbo_for_frame(_: *mut c_void, info: *const fl::FlutterFrameInfo) -> u32 {
    let a = app();
    let size = unsafe { (*info).size };
    if size.width != WIDTH || size.height != HEIGHT {
        say!("frame size {}x{} differs from the buffers", size.width, size.height);
    }
    let mut g = a.lock();
    if g.buffers.is_empty() {
        create_buffers(a, &mut g);
    }
    let mut waited = 0.0;
    let pick = loop {
        if QUIT.load(SeqCst) {
            return 0;
        }
        if let Some(i) = g.buffers.iter().position(|b| b.state == Use::Free) {
            break i;
        }
        let t0 = now_s();
        g = a.freed.wait_timeout(g, Duration::from_millis(100)).unwrap().0;
        waited += now_s() - t0;
        if QUIT.load(SeqCst) {
            return 0;
        }
        // Only the local, fence-complete frame can be reused before a release.
        if waited > 1.0
            && let Some(i) = g.ready.take()
        {
            g.undrawn -= 1;
            break i;
        }
    };
    if waited > 0.0 {
        g.counts.waits += 1;
        g.counts.wait_ms += waited * 1e3;
    }
    let (req_at, fire_at, continuous, frame_time) = g.pending_frames.pop_front().unwrap_or((0.0, 0.0, false, 0.0));
    g.buffers[pick].req_at = req_at;
    g.buffers[pick].fire_at = fire_at;
    g.buffers[pick].continuous = continuous;
    g.buffers[pick].frame_time = frame_time;
    g.buffers[pick].state = Use::Rendering;
    g.rendering = Some(pick);
    g.buffers[pick].fbo
}

/// Prepare the frame the GPU finished for sending, unless Kodi is showing
/// the window and has yet to draw the frame before it: Kodi keeps one frame
/// pending for its next draw.
fn take_ready(g: &mut Shared) -> Option<PendingSend> {
    let i = g.ready?;
    if g.shown && g.awaiting_draw.is_some() {
        return None;
    }
    g.ready = None;
    g.awaiting_draw = Some(i);
    let b = &mut g.buffers[i];
    b.needs_draw_reply = true;
    let buffer = if !b.imported {
        b.imported = true;
        Some((buffer_msg(b), b.dmabuf.as_raw_fd()))
    } else {
        None
    };
    b.state = Use::Submitted;
    b.sent_at = now_s();
    Some(PendingSend { buffer, frame: Msg::new(kind::FRAME, b.id) })
}

/// The add-on reads a buffer as soon as it receives the frame, so each frame
/// waits for its GPU fence first. This thread does that waiting, which lets
/// the raster thread start the next frame while the GPU finishes this one.
fn submit_thread(a: &App) {
    let mut g = a.lock();
    loop {
        g = a.queued.wait_while(g, |g| g.queue.is_empty() && !QUIT.load(SeqCst)).unwrap();
        if QUIT.load(SeqCst) {
            break;
        }
        let i = g.queue.pop_front().unwrap();
        let fence = std::mem::replace(&mut g.buffers[i].fence, gl::NONE);
        drop(g);
        if !fence.is_null() {
            unsafe {
                (a.api.eglClientWaitSyncKHR)(a.dpy, fence, 0, gl::EGL_FOREVER_KHR);
                (a.api.eglDestroySyncKHR)(a.dpy, fence);
            }
        }
        if QUIT.load(SeqCst) {
            break;
        }
        let rendered = now_s();
        g = a.lock();
        g.buffers[i].rendered_at = rendered;
        // Kodi stopped drawing while another frame finished. Keep the latest.
        if let Some(old) = g.ready.replace(i) {
            g.buffers[old].state = Use::Free;
            g.undrawn -= 1;
            a.freed.notify_all();
        }
        if let Some(pending) = take_ready(&mut g) {
            drop(g);
            send_ready(a, pending);
            g = a.lock();
        }
    }
}

unsafe extern "C" fn present(_: *mut c_void, _: *const fl::FlutterPresentInfo) -> bool {
    let a = app();
    let api = &a.api;
    let fence = unsafe { (api.eglCreateSyncKHR)(a.dpy, gl::EGL_SYNC_FENCE_KHR, null()) };
    unsafe { (api.glFlush)() };
    if fence.is_null() {
        unsafe { (api.glFinish)() };
    }
    let mut g = a.lock();
    let Some(i) = g.rendering.take() else {
        if !fence.is_null() {
            unsafe { (api.eglDestroySyncKHR)(a.dpy, fence) };
        }
        return false;
    };
    g.buffers[i].present_at = now_s();
    g.buffers[i].fence = fence;
    g.buffers[i].state = Use::Queued;
    if g.open > 0 {
        g.open -= 1;
    }
    g.undrawn += 1;
    g.counts.presented += 1;
    g.queue.push_back(i);
    a.queued.notify_one();
    drop(g);
    // A finished frame can let the next one start.
    wake_main();
    true
}

fn frames_idle(g: &Shared) -> bool {
    !g.shown
        || (g.open == 0
            && g.rendering.is_none()
            && g.queue.is_empty()
            && g.ready.is_none()
            && g.awaiting_draw.is_none())
}

fn take_drawn_waiters(g: &mut Shared) -> Vec<*const fl::FlutterPlatformMessageResponseHandle> {
    if frames_idle(g) { std::mem::take(&mut g.drawn_waiters) } else { Vec::new() }
}

fn reply_waiters(a: &App, waiters: Vec<*const fl::FlutterPlatformMessageResponseHandle>) {
    for handle in waiters {
        unsafe { fl::FlutterEngineSendPlatformMessageResponse(a.engine(), handle, null(), 0) };
    }
}

fn on_producer(a: &App) {
    let mut bytes = [0u8; protocol::SIZE];
    let n = unsafe { libc::recv(a.producer.as_raw_fd(), bytes.as_mut_ptr().cast(), bytes.len(), 0) };
    if n != bytes.len() as isize {
        say!("producer socket closed");
        EXIT_CODE.store(DISPLAY_GONE, SeqCst);
        QUIT.store(true, SeqCst);
        return;
    }
    let m = Msg::from_bytes(&bytes);
    let mut g = a.lock();
    let b = (m.id >= 1 && m.id as usize <= g.buffers.len()).then(|| m.id as usize - 1);
    // Closing the window can release a selected buffer before its first draw.
    if matches!(m.kind, kind::DRAWN | kind::RELEASED)
        && let Some(i) = b
        && g.buffers[i].needs_draw_reply
    {
        g.buffers[i].needs_draw_reply = false;
        g.undrawn -= 1;
        if g.awaiting_draw == Some(i) {
            g.awaiting_draw = None;
            if let Some(pending) = take_ready(&mut g) {
                drop(g);
                send_ready(a, pending);
                if QUIT.load(SeqCst) {
                    return;
                }
                g = a.lock();
            }
        }
    }
    match m.kind {
        kind::DRAWN => {
            if let Some(i) = b {
                let t = now_s();
                let b = &g.buffers[i];
                let (rendered, sent, req, fire, present, cont) =
                    (b.rendered_at, b.sent_at, b.req_at, b.fire_at, b.present_at, u8::from(b.continuous));
                let time = b.frame_time;
                if let Some(log) = &mut g.frame_log {
                    let _ = writeln!(
                        log,
                        "{rendered:.6} {sent:.6} {t:.6} {req:.6} {fire:.6} {present:.6} {cont} {time:.6}"
                    );
                }
                let latency = (t - sent) * 1e3;
                let c = &mut g.counts;
                c.latency_sum += latency;
                c.latency_max = c.latency_max.max(latency);
                c.drawn += 1;
            }
            if !g.started {
                g.started = true;
                say!("first frame drawn");
            }
            if g.undrawn + g.open < IN_FLIGHT && (g.shown || now_ns().saturating_sub(g.last_vsync) >= FRAME_NS) {
                g = fire_vsync(a, g);
            }
        }
        kind::RELEASED => {
            if let Some(i) = b
                && g.buffers[i].state == Use::Submitted
            {
                g.buffers[i].state = Use::Free;
            }
            a.freed.notify_all();
        }
        kind::RESET => {
            // Held ids receive their own release. A frame sent across the
            // reset can still be waiting for its replies.
            for b in &mut g.buffers {
                b.imported = false;
            }
            say!("display reset");
        }
        kind::HIDDEN => {
            g.shown = false;
            let pending = take_ready(&mut g);
            let waiters = take_drawn_waiters(&mut g);
            dev_say!("hidden");
            drop(g);
            if let Some(pending) = pending {
                send_ready(a, pending);
            }
            reply_waiters(a, waiters);
            return;
        }
        kind::SHOWN => {
            g.shown = true;
            dev_say!("shown");
        }
        kind::HELLO => dev_say!("display accepted protocol {}", m.id),
        kind::REFUSED => die!("display refused protocol, supports {}", m.id),
        other => say!("producer message {other}"),
    }
    let waiters = take_drawn_waiters(&mut g);
    drop(g);
    reply_waiters(a, waiters);
}

// ------------------------------------------------------- platform thread

unsafe extern "C" fn on_main_thread(_: *mut c_void) -> bool {
    unsafe { libc::pthread_equal(libc::pthread_self(), app().main_thread) != 0 }
}

unsafe extern "C" fn post_task(task: fl::FlutterTask, target: u64, _: *mut c_void) {
    app().lock().tasks.push(task, target);
    wake_main();
}

/// Run due tasks; return ms until the next one, if any.
fn run_tasks(a: &App) -> Option<i32> {
    loop {
        let mut g = a.lock();
        let t = unsafe { fl::FlutterEngineGetCurrentTime() };
        let Some(task) = g.tasks.pop_due(t) else {
            return g.tasks.next_timeout_ms(t);
        };
        drop(g);
        unsafe { fl::FlutterEngineRunTask(a.engine(), &task) };
    }
}

unsafe extern "C" fn on_platform_message(msg: *const fl::FlutterPlatformMessage, _: *mut c_void) {
    let a = app();
    let msg = unsafe { &*msg };
    if msg.response_handle.is_null() {
        return;
    }
    if !msg.channel.is_null() && unsafe { CStr::from_ptr(msg.channel) }.to_bytes() == b"oriel/drawn" {
        let mut g = a.lock();
        if !frames_idle(&g) {
            g.drawn_waiters.push(msg.response_handle);
            return;
        }
    }
    unsafe { fl::FlutterEngineSendPlatformMessageResponse(a.engine(), msg.response_handle, null(), 0) };
}

unsafe extern "C" fn on_log(_: *const c_char, message: *const c_char, _: *mut c_void) {
    if message.is_null() {
        return;
    }
    let message = unsafe { CStr::from_ptr(message) }.to_string_lossy();
    write_line(format!("dart: {message}\n"));
}

fn report(a: &App, usage: &mut stats::Usage, last: bool) {
    if a.stats_every <= 0.0 {
        return;
    }
    let t = now_s();
    let since = a.lock().counts.since;
    if !last && t - since < a.stats_every {
        return;
    }
    let span = t - since;
    let r = usage.read(span);
    let mut g = a.lock();
    let c = std::mem::take(&mut g.counts);
    g.counts.since = t;
    drop(g);
    if c.presented > 0 || c.drawn > 0 {
        say!(
            "stats: {:.1} fps drawn, draw latency avg {:.1} max {:.1} ms, buffer waits {} ({:.0} ms), \
             gpu {:.0}%, cpu {:.0}% of one core, pss {:.0} MB, gpu mem {:.0} MB",
            if span > 0.0 { c.drawn as f64 / span } else { 0.0 },
            if c.drawn > 0 { c.latency_sum / c.drawn as f64 } else { 0.0 },
            c.latency_max,
            c.waits,
            c.wait_ms,
            r.gpu_pct,
            r.cpu_pct,
            r.pss_mb,
            r.gpu_mb
        );
    } else {
        say!(
            "idle: gpu {:.0}%, cpu {:.0}% of one core, pss {:.0} MB, gpu mem {:.0} MB",
            r.gpu_pct,
            r.cpu_pct,
            r.pss_mb,
            r.gpu_mb
        );
    }
}

extern "C" fn on_signal(_: c_int) {
    QUIT.store(true, SeqCst);
    wake_main();
}

// ------------------------------------------------------------------- main

struct Egl {
    gbm: Handle,
    dpy: Handle,
    ctx: Handle,
    resource_ctx: Handle,
}

fn init_egl(api: &gl::Api) -> Egl {
    let device = std::env::var("ORIEL_DRM_DEVICE").ok();
    let fd = device
        .iter()
        .map(String::as_str)
        .chain(["/dev/dri/renderD128", "/dev/dri/card0"])
        .find_map(|path| {
            let file = std::fs::OpenOptions::new().read(true).write(true).open(path).ok()?;
            dev_say!("GBM device {path}");
            Some(OwnedFd::from(file))
        })
        .unwrap_or_else(|| die!("no DRM device for GBM"));
    unsafe {
        // GBM keeps using the device for the life of the process.
        let gbm = (api.gbm_create_device)(fd.into_raw_fd());
        if gbm.is_null() {
            die!("gbm_create_device failed");
        }
        let dpy = match api.eglGetPlatformDisplayEXT {
            Some(get) => get(gl::EGL_PLATFORM_GBM_KHR, gbm, null()),
            None => (api.eglGetDisplay)(gbm),
        };
        if dpy.is_null() {
            die!("no EGL display");
        }
        let (mut major, mut minor) = (0, 0);
        if (api.eglInitialize)(dpy, &mut major, &mut minor) == 0 {
            die!("eglInitialize: {:#x}", (api.eglGetError)());
        }
        let vendor_ptr = (api.eglQueryString)(dpy, gl::EGL_VENDOR);
        let vendor = if vendor_ptr.is_null() {
            std::borrow::Cow::Borrowed("")
        } else {
            CStr::from_ptr(vendor_ptr).to_string_lossy()
        };
        say!("EGL {major}.{minor} {vendor}");
        if (api.eglBindAPI)(gl::EGL_OPENGL_ES_API) == 0 {
            die!("eglBindAPI: {:#x}", (api.eglGetError)());
        }
        #[rustfmt::skip]
        let config_attrs = [
            gl::EGL_RED_SIZE, 8, gl::EGL_GREEN_SIZE, 8, gl::EGL_BLUE_SIZE, 8, gl::EGL_ALPHA_SIZE, 8,
            gl::EGL_STENCIL_SIZE, 8, gl::EGL_RENDERABLE_TYPE, gl::EGL_OPENGL_ES3_BIT,
            gl::EGL_SURFACE_TYPE, 0, // any: rendering goes to framebuffer objects
            gl::EGL_NONE,
        ];
        let mut config = gl::NONE;
        let mut count = 0;
        if (api.eglChooseConfig)(dpy, config_attrs.as_ptr(), &mut config, 1, &mut count) == 0 || count < 1 {
            die!("no EGL config");
        }
        let ctx_attrs = [gl::EGL_CONTEXT_CLIENT_VERSION, 3, gl::EGL_NONE];
        let ctx = (api.eglCreateContext)(dpy, config, gl::NONE, ctx_attrs.as_ptr());
        let resource_ctx = (api.eglCreateContext)(dpy, config, ctx, ctx_attrs.as_ptr());
        if ctx.is_null() || resource_ctx.is_null() {
            die!("eglCreateContext: {:#x}", (api.eglGetError)());
        }
        if (api.eglMakeCurrent)(dpy, gl::NONE, gl::NONE, ctx) == 0 {
            die!("eglMakeCurrent: {:#x}", (api.eglGetError)());
        }
        say!("GL {} / {}", api.string(gl::GL_RENDERER), api.string(gl::GL_VERSION));
        (api.eglMakeCurrent)(dpy, gl::NONE, gl::NONE, gl::NONE);
        Egl { gbm, dpy, ctx, resource_ctx }
    }
}

/// An environment variable parsed as a number, or `default` when unset.
fn env_number<T: std::str::FromStr>(name: &str, default: T) -> T {
    match std::env::var(name) {
        Ok(value) => value.trim().parse().unwrap_or_else(|_| die!("{name} must be a number")),
        Err(_) => default,
    }
}

fn path_cstring(path: &Path) -> CString {
    CString::new(path.as_os_str().as_bytes()).unwrap_or_else(|_| die!("{} contains a NUL byte", path.display()))
}

#[repr(C)]
struct SchedAttr {
    size: u32,
    sched_policy: u32,
    sched_flags: u64,
    sched_nice: i32,
    sched_priority: u32,
    sched_runtime: u64,
    sched_deadline: u64,
    sched_period: u64,
    sched_util_min: u32,
    sched_util_max: u32,
}

const SCHED_FLAG_KEEP_POLICY: u64 = 0x08;
const SCHED_FLAG_KEEP_PARAMS: u64 = 0x10;
const SCHED_FLAG_UTIL_CLAMP_MIN: u64 = 0x20;

/// On asymmetric CPUs, steer the embedder and the threads it spawns onto the
/// faster cores via uclamp, falling back to CPU affinity when the kernel lacks
/// uclamp and at least two faster cores are online.
fn prefer_big_cores() {
    let Ok(entries) = std::fs::read_dir("/sys/devices/system/cpu") else { return };
    let mut caps = Vec::new();
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(rest) = name.to_str().and_then(|s| s.strip_prefix("cpu")) else { continue };
        let Ok(id) = rest.parse::<usize>() else { continue };
        let path = entry.path();
        if let Ok(online) = std::fs::read_to_string(path.join("online"))
            && online.trim() == "0"
        {
            continue;
        }
        if let Ok(raw) = std::fs::read_to_string(path.join("cpu_capacity"))
            && let Ok(cap) = raw.trim().parse::<u32>()
        {
            caps.push((id, cap));
        }
    }
    let Some(min_cap) = caps.iter().map(|&(_, c)| c).min() else { return };
    let Some(next_cap) = caps.iter().map(|&(_, c)| c).filter(|&c| c > min_cap).min() else { return };
    let max_cap = caps.iter().map(|&(_, c)| c).max().unwrap_or(next_cap);
    let floor = ((min_cap + next_cap) / 2).clamp(min_cap + 1, 1024);
    let attr = SchedAttr {
        size: size_of::<SchedAttr>() as u32,
        sched_policy: 0,
        sched_flags: SCHED_FLAG_KEEP_POLICY | SCHED_FLAG_KEEP_PARAMS | SCHED_FLAG_UTIL_CLAMP_MIN,
        sched_nice: 0,
        sched_priority: 0,
        sched_runtime: 0,
        sched_deadline: 0,
        sched_period: 0,
        sched_util_min: floor,
        sched_util_max: 1024,
    };
    let rc = unsafe { libc::syscall(libc::SYS_sched_setattr, 0 as libc::pid_t, &raw const attr, 0 as libc::c_uint) };
    if rc == 0 {
        dev_say!("scheduler uclamp_min {floor} (core capacities {min_cap}..{max_cap})");
        return;
    }
    let fast: Vec<usize> =
        caps.iter().filter(|&&(id, c)| c > min_cap && id < libc::CPU_SETSIZE as usize).map(|&(id, _)| id).collect();
    if fast.len() < 2 {
        return;
    }
    unsafe {
        let mut set: libc::cpu_set_t = std::mem::zeroed();
        for &id in &fast {
            libc::CPU_SET(id, &mut set);
        }
        if libc::sched_setaffinity(0, size_of::<libc::cpu_set_t>(), &raw const set) == 0 {
            dev_say!("scheduler affinity {} fast cores (capacity > {min_cap})", fast.len());
        }
    }
}

fn main() {
    let args: Vec<_> = std::env::args_os().collect();
    if args.len() < 2 {
        die!("usage: oriel-app <bundle-dir> [engine flags...]");
    }
    let bundle = Path::new(&args[1]);
    DEV_LOG.store(std::env::var("ORIEL_DEV_LOG").as_deref() == Ok("1"), SeqCst);
    prefer_big_cores();
    let wake = unsafe { libc::eventfd(0, libc::EFD_CLOEXEC | libc::EFD_NONBLOCK) };
    if wake < 0 {
        die!("eventfd: {}", std::io::Error::last_os_error());
    }
    WAKE.store(wake, SeqCst);
    let nbuffers: usize = env_number("ORIEL_BUFFERS", 4);
    if !(2..=MAX_BUFFERS).contains(&nbuffers) {
        die!("ORIEL_BUFFERS must be 2 to {MAX_BUFFERS}");
    }
    let samples = env_number("ORIEL_MSAA", 4).max(1);
    let stats_every: f64 = env_number("ORIEL_STATS", 0.0);
    if !stats_every.is_finite() {
        die!("ORIEL_STATS must be finite");
    }
    unsafe {
        let handler = on_signal as extern "C" fn(c_int) as libc::sighandler_t;
        libc::signal(libc::SIGTERM, handler);
        libc::signal(libc::SIGINT, handler);
        libc::umask(0o077);
    }
    let frame_log = std::env::var_os("ORIEL_FRAME_LOG").map(|path| match File::create(&path) {
        Ok(file) => LineWriter::new(file),
        Err(e) => die!("cannot open {}: {e}", path.to_string_lossy()),
    });

    let api = gl::Api::load();
    let egl = init_egl(&api);
    let producer = connect_producer();

    let app = APP.get_or_init(|| App {
        api,
        dpy: egl.dpy,
        ctx: egl.ctx,
        resource_ctx: egl.resource_ctx,
        gbm: egl.gbm,
        engine: AtomicPtr::new(null_mut()),
        main_thread: unsafe { libc::pthread_self() },
        producer,
        send_lock: Mutex::new(()),
        nbuffers,
        stats_every,
        shared: Mutex::new(Shared {
            buffers: Vec::with_capacity(nbuffers),
            samples,
            rendering: None,
            queue: VecDeque::with_capacity(nbuffers),
            awaiting_draw: None,
            ready: None,
            undrawn: 0,
            open: 0,
            open_since: 0,
            started: false,
            shown: false,
            baton: None,
            baton_since: 0,
            baton_req_at: 0.0,
            baton_continuous: false,
            last_vsync: 0,
            clock: FrameClock::new(),
            pending_frames: VecDeque::with_capacity(4),
            tasks: TaskQueue::default(),
            drawn_waiters: Vec::new(),
            counts: Counts::default(),
            frame_log,
        }),
        freed: Condvar::new(),
        queued: Condvar::new(),
    });
    if let Err(e) = send_msg(app, &Msg::new(kind::HELLO, protocol::VERSION), None) {
        die!("producer send: {e}");
    }

    let assets = path_cstring(&bundle.join("flutter_assets"));
    let icu = path_cstring(&bundle.join("icudtl.dat"));
    let aot = bundle.join("app.so");

    let mut renderer = fl::FlutterRendererConfig { type_: fl::kOpenGL, ..Default::default() };
    renderer.__bindgen_anon_1.open_gl = fl::FlutterOpenGLRendererConfig {
        struct_size: size_of::<fl::FlutterOpenGLRendererConfig>(),
        make_current: Some(make_current),
        clear_current: Some(clear_current),
        make_resource_current: Some(make_resource_current),
        fbo_reset_after_present: true,
        gl_proc_resolver: Some(gl_proc),
        fbo_with_frame_info_callback: Some(fbo_for_frame),
        present_with_info: Some(present),
        ..Default::default()
    };

    let platform = fl::FlutterTaskRunnerDescription {
        struct_size: size_of::<fl::FlutterTaskRunnerDescription>(),
        runs_task_on_current_thread_callback: Some(on_main_thread),
        post_task_callback: Some(post_task),
        identifier: 1,
        ..Default::default()
    };
    let runners = fl::FlutterCustomTaskRunners {
        struct_size: size_of::<fl::FlutterCustomTaskRunners>(),
        platform_task_runner: &platform,
        ..Default::default()
    };

    let flags = std::env::var("ORIEL_ENGINE_FLAGS").unwrap_or_default();
    let engine_args: Vec<CString> = [c"oriel-app".to_owned(), c"--enable-impeller=true".to_owned()]
        .into_iter()
        .chain(
            args[2..]
                .iter()
                .map(|a| CString::new(a.as_bytes()).unwrap_or_else(|_| die!("argument contains a NUL byte"))),
        )
        .chain(flags.split(' ').filter(|f| !f.is_empty()).map(|f| CString::new(f).unwrap()))
        .collect();
    let engine_argv: Vec<*const c_char> = engine_args.iter().map(|a| a.as_ptr()).collect();

    let mut project = fl::FlutterProjectArgs {
        struct_size: size_of::<fl::FlutterProjectArgs>(),
        assets_path: assets.as_ptr(),
        icu_data_path: icu.as_ptr(),
        command_line_argc: engine_argv.len() as c_int,
        command_line_argv: engine_argv.as_ptr(),
        platform_message_callback: Some(on_platform_message),
        vsync_callback: Some(on_vsync_request),
        custom_task_runners: &runners,
        log_message_callback: Some(on_log),
        log_tag: c"oriel".as_ptr(),
        ..Default::default()
    };

    let aot_path = path_cstring(&aot);
    if unsafe { fl::FlutterEngineRunsAOTCompiledDartCode() } {
        if unsafe { libc::access(aot_path.as_ptr(), libc::R_OK) } != 0 {
            die!("release engine needs {}", aot.display());
        }
        let mut source =
            fl::FlutterEngineAOTDataSource { type_: fl::kFlutterEngineAOTDataSourceTypeElfPath, ..Default::default() };
        source.__bindgen_anon_1.elf_path = aot_path.as_ptr();
        if unsafe { fl::FlutterEngineCreateAOTData(&source, &mut project.aot_data) } != fl::kSuccess {
            die!("cannot load {}", aot.display());
        }
        say!("AOT engine, {}", aot.display());
    } else {
        say!("JIT (debug) engine");
    }

    let mut engine = null_mut();
    let result = unsafe {
        fl::FlutterEngineInitialize(fl::FLUTTER_ENGINE_VERSION as usize, &renderer, &project, null_mut(), &mut engine)
    };
    if result != fl::kSuccess {
        die!("FlutterEngineInitialize failed: {result}");
    }
    app.engine.store(engine, SeqCst);
    let result = unsafe { fl::FlutterEngineRunInitialized(engine) };
    if result != fl::kSuccess {
        die!("FlutterEngineRunInitialized failed: {result}");
    }

    let metrics = fl::FlutterWindowMetricsEvent {
        struct_size: size_of::<fl::FlutterWindowMetricsEvent>(),
        width: WIDTH as usize,
        height: HEIGHT as usize,
        pixel_ratio: 1.0,
        ..Default::default()
    };
    unsafe { fl::FlutterEngineSendWindowMetricsEvent(engine, &metrics) };
    let submit_handle = std::thread::Builder::new()
        .name("oriel-submit".into())
        .spawn(move || submit_thread(app))
        .unwrap_or_else(|e| die!("submit thread: {e}"));
    app.lock().counts.since = now_s();
    say!("running {} at {WIDTH}x{HEIGHT}, {nbuffers} buffers, {samples}x MSAA", bundle.display());

    let mut usage = stats::Usage::default();
    while !QUIT.load(SeqCst) {
        let mut timeout = run_tasks(app);
        let mut g = app.lock();
        let t = now_ns();
        if g.open > 0 && g.rendering.is_none() && t.saturating_sub(g.open_since) > WATCHDOG_NS {
            dev_say!(
                "watchdog: cleared {} open frame(s) after {} ms",
                g.open,
                t.saturating_sub(g.open_since) / 1_000_000
            );
            g.open = 0;
            g.pending_frames.clear();
        }
        if !g.drawn_waiters.is_empty() && g.open > 0 && g.rendering.is_none() {
            let left = WATCHDOG_NS.saturating_sub(t.saturating_sub(g.open_since));
            let ms = (left / 1_000_000) as i32 + 1;
            timeout = Some(timeout.map_or(ms, |cur| cur.min(ms)));
        }
        if g.baton.is_some() {
            // Start the next frame once fewer than IN_FLIGHT are rendering or
            // waiting for Kodi. A vsync that produced no frame, or a frame Kodi
            // never draws, stops blocking after WATCHDOG_NS. When hidden, pace
            // vsyncs to FRAME_NS so superseded frames do not spin uncapped.
            let since_last = t.saturating_sub(g.last_vsync);
            let age = t.saturating_sub(g.baton_since);
            if !g.shown && since_last < FRAME_NS {
                let ms = ((FRAME_NS - since_last) / 1_000_000) as i32 + 1;
                timeout = Some(timeout.map_or(ms, |t| t.min(ms)));
            } else if g.undrawn + g.open < IN_FLIGHT || age > WATCHDOG_NS {
                if g.undrawn + g.open >= IN_FLIGHT {
                    dev_say!(
                        "watchdog: forcing vsync after {} ms (undrawn {}, open {})",
                        age / 1_000_000,
                        g.undrawn,
                        g.open
                    );
                }
                g = fire_vsync(app, g);
            } else {
                let ms = ((WATCHDOG_NS - age) / 1_000_000) as i32 + 1;
                timeout = Some(timeout.map_or(ms, |t| t.min(ms)));
            }
        }
        let waiters = take_drawn_waiters(&mut g);
        drop(g);
        reply_waiters(app, waiters);
        if stats_every > 0.0 {
            let ms = (stats_every * 1000.0).clamp(1.0, i32::MAX as f64) as i32;
            timeout = Some(timeout.map_or(ms, |t| t.min(ms)));
        }
        let mut fds = [
            libc::pollfd { fd: wake, events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: app.producer.as_raw_fd(), events: libc::POLLIN, revents: 0 },
        ];
        if unsafe { libc::poll(fds.as_mut_ptr(), 2, timeout.unwrap_or(-1)) } < 0 {
            let error = std::io::Error::last_os_error();
            if error.kind() != std::io::ErrorKind::Interrupted {
                die!("poll: {error}");
            }
        }
        if fds[0].revents & libc::POLLIN != 0 {
            let mut value = 0u64;
            unsafe { libc::read(wake, (&raw mut value).cast(), 8) };
        }
        if fds[1].revents != 0 {
            on_producer(app);
        }
        report(app, &mut usage, false);
    }

    // Wake and join helper threads before tearing down the engine so no thread
    // touches EGL or the producer socket concurrently with shutdown.
    drop(app.lock());
    app.queued.notify_all();
    app.freed.notify_all();
    let _ = submit_handle.join();
    let waiters = std::mem::take(&mut app.lock().drawn_waiters);
    reply_waiters(app, waiters);
    report(app, &mut usage, true);
    say!("shutting down");
    unsafe { fl::FlutterEngineShutdown(engine) };
    if !project.aot_data.is_null() {
        unsafe { fl::FlutterEngineCollectAOTData(project.aot_data) };
    }
    std::process::exit(EXIT_CODE.load(SeqCst));
}
