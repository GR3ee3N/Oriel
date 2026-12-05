//! EGL, GLES and GBM, loaded at run time. The box supplies all three from
//! libMali.so, so the binary carries no build-time library contract.

#![allow(non_snake_case)]

use std::ffi::{CStr, c_char, c_int, c_uint, c_void};
use std::mem::{size_of, transmute_copy};

/// An EGL display, config, context, image or sync, or a GBM device or buffer.
pub type Handle = *mut c_void;
pub type EGLint = i32;
pub type EGLenum = c_uint;
pub type EGLBoolean = c_uint;
pub type GLenum = c_uint;
pub type GLuint = c_uint;
pub type GLint = c_int;
pub type GLsizei = c_int;

pub const NONE: Handle = std::ptr::null_mut();

pub const EGL_NONE: EGLint = 0x3038;
pub const EGL_VENDOR: EGLint = 0x3053;
pub const EGL_RED_SIZE: EGLint = 0x3024;
pub const EGL_GREEN_SIZE: EGLint = 0x3023;
pub const EGL_BLUE_SIZE: EGLint = 0x3022;
pub const EGL_ALPHA_SIZE: EGLint = 0x3021;
pub const EGL_STENCIL_SIZE: EGLint = 0x3026;
pub const EGL_RENDERABLE_TYPE: EGLint = 0x3040;
pub const EGL_OPENGL_ES3_BIT: EGLint = 0x0040;
pub const EGL_SURFACE_TYPE: EGLint = 0x3033;
pub const EGL_CONTEXT_CLIENT_VERSION: EGLint = 0x3098;
pub const EGL_OPENGL_ES_API: EGLenum = 0x30A0;
pub const EGL_PLATFORM_GBM_KHR: EGLenum = 0x31D7;
pub const EGL_WIDTH: EGLint = 0x3057;
pub const EGL_HEIGHT: EGLint = 0x3056;
pub const EGL_LINUX_DMA_BUF_EXT: EGLenum = 0x3270;
pub const EGL_LINUX_DRM_FOURCC_EXT: EGLint = 0x3271;
pub const EGL_DMA_BUF_PLANE0_FD_EXT: EGLint = 0x3272;
pub const EGL_DMA_BUF_PLANE0_OFFSET_EXT: EGLint = 0x3273;
pub const EGL_DMA_BUF_PLANE0_PITCH_EXT: EGLint = 0x3274;
pub const EGL_DMA_BUF_PLANE0_MODIFIER_LO_EXT: EGLint = 0x3443;
pub const EGL_DMA_BUF_PLANE0_MODIFIER_HI_EXT: EGLint = 0x3444;
pub const EGL_SYNC_FENCE_KHR: EGLenum = 0x30F9;
pub const EGL_FOREVER_KHR: u64 = u64::MAX;

pub const GL_TEXTURE_2D: GLenum = 0x0DE1;
pub const GL_TEXTURE_MIN_FILTER: GLenum = 0x2801;
pub const GL_TEXTURE_MAG_FILTER: GLenum = 0x2800;
pub const GL_LINEAR: GLint = 0x2601;
pub const GL_RENDERER: GLenum = 0x1F01;
pub const GL_VERSION: GLenum = 0x1F02;
pub const GL_EXTENSIONS: GLenum = 0x1F03;
pub const GL_MAX_SAMPLES_EXT: GLenum = 0x8D57;
pub const GL_FRAMEBUFFER: GLenum = 0x8D40;
pub const GL_RENDERBUFFER: GLenum = 0x8D41;
pub const GL_COLOR_ATTACHMENT0: GLenum = 0x8CE0;
pub const GL_DEPTH_STENCIL_ATTACHMENT: GLenum = 0x821A;
pub const GL_DEPTH24_STENCIL8: GLenum = 0x88F0;
pub const GL_FRAMEBUFFER_COMPLETE: GLenum = 0x8CD5;

/// DRM fourcc 'AR24'.
pub const GBM_FORMAT_ARGB8888: u32 = 0x3432_5241;
pub const GBM_BO_USE_RENDERING: u32 = 1 << 2;

pub struct Api {
    libgles: usize,

    pub eglGetProcAddress: unsafe extern "C" fn(*const c_char) -> *mut c_void,
    pub eglGetDisplay: unsafe extern "C" fn(Handle) -> Handle,
    pub eglGetPlatformDisplayEXT: Option<unsafe extern "C" fn(EGLenum, Handle, *const EGLint) -> Handle>,
    pub eglInitialize: unsafe extern "C" fn(Handle, *mut EGLint, *mut EGLint) -> EGLBoolean,
    pub eglBindAPI: unsafe extern "C" fn(EGLenum) -> EGLBoolean,
    pub eglChooseConfig: unsafe extern "C" fn(Handle, *const EGLint, *mut Handle, EGLint, *mut EGLint) -> EGLBoolean,
    pub eglCreateContext: unsafe extern "C" fn(Handle, Handle, Handle, *const EGLint) -> Handle,
    pub eglMakeCurrent: unsafe extern "C" fn(Handle, Handle, Handle, Handle) -> EGLBoolean,
    pub eglGetError: unsafe extern "C" fn() -> EGLint,
    pub eglQueryString: unsafe extern "C" fn(Handle, EGLint) -> *const c_char,
    pub eglCreateImageKHR: unsafe extern "C" fn(Handle, Handle, EGLenum, *mut c_void, *const EGLint) -> Handle,
    pub eglCreateSyncKHR: unsafe extern "C" fn(Handle, EGLenum, *const EGLint) -> Handle,
    pub eglClientWaitSyncKHR: unsafe extern "C" fn(Handle, Handle, EGLint, u64) -> EGLint,
    pub eglDestroySyncKHR: unsafe extern "C" fn(Handle, Handle) -> EGLBoolean,

    pub gbm_create_device: unsafe extern "C" fn(c_int) -> Handle,
    pub gbm_bo_create: unsafe extern "C" fn(Handle, u32, u32, u32, u32) -> Handle,
    pub gbm_bo_get_fd: unsafe extern "C" fn(Handle) -> c_int,
    pub gbm_bo_get_stride: unsafe extern "C" fn(Handle) -> u32,
    pub gbm_bo_get_modifier: Option<unsafe extern "C" fn(Handle) -> u64>,
    pub gbm_bo_get_offset: Option<unsafe extern "C" fn(Handle, c_int) -> u32>,

    pub glEGLImageTargetTexture2DOES: unsafe extern "C" fn(GLenum, Handle),
    pub glGenTextures: unsafe extern "C" fn(GLsizei, *mut GLuint),
    pub glBindTexture: unsafe extern "C" fn(GLenum, GLuint),
    pub glTexParameteri: unsafe extern "C" fn(GLenum, GLenum, GLint),
    pub glGenFramebuffers: unsafe extern "C" fn(GLsizei, *mut GLuint),
    pub glBindFramebuffer: unsafe extern "C" fn(GLenum, GLuint),
    pub glFramebufferTexture2D: unsafe extern "C" fn(GLenum, GLenum, GLenum, GLuint, GLint),
    pub glGenRenderbuffers: unsafe extern "C" fn(GLsizei, *mut GLuint),
    pub glBindRenderbuffer: unsafe extern "C" fn(GLenum, GLuint),
    pub glRenderbufferStorage: unsafe extern "C" fn(GLenum, GLenum, GLsizei, GLsizei),
    pub glFramebufferRenderbuffer: unsafe extern "C" fn(GLenum, GLenum, GLenum, GLuint),
    pub glFramebufferTexture2DMultisampleEXT:
        Option<unsafe extern "C" fn(GLenum, GLenum, GLenum, GLuint, GLint, GLsizei)>,
    pub glRenderbufferStorageMultisampleEXT: Option<unsafe extern "C" fn(GLenum, GLsizei, GLenum, GLsizei, GLsizei)>,
    pub glGetIntegerv: unsafe extern "C" fn(GLenum, *mut GLint),
    pub glGetString: unsafe extern "C" fn(GLenum) -> *const c_char,
    pub glCheckFramebufferStatus: unsafe extern "C" fn(GLenum) -> GLenum,
    pub glFlush: unsafe extern "C" fn(),
    pub glFinish: unsafe extern "C" fn(),
}

fn open_first(names: &[&CStr]) -> *mut c_void {
    for name in names {
        let lib = unsafe { libc::dlopen(name.as_ptr(), libc::RTLD_NOW | libc::RTLD_GLOBAL) };
        if !lib.is_null() {
            return lib;
        }
    }
    std::ptr::null_mut()
}

/// Turn a symbol address into a function pointer of type `F`.
///
/// # Safety
/// `F` must be the function pointer type of the symbol.
unsafe fn function<F>(address: *mut c_void) -> Option<F> {
    const { assert!(size_of::<F>() == size_of::<*mut c_void>()) };
    (!address.is_null()).then(|| unsafe { transmute_copy(&address) })
}

fn dlsym(lib: *mut c_void, name: &CStr) -> *mut c_void {
    unsafe { libc::dlsym(lib, name.as_ptr()) }
}

fn need<F>(address: *mut c_void, name: &CStr) -> F {
    unsafe { function(address) }.unwrap_or_else(|| die!("missing {}", name.to_string_lossy()))
}

impl Api {
    pub fn load() -> Api {
        let libegl = open_first(&[c"libEGL.so.1", c"libEGL.so", c"libMali.so"]);
        let libgles = open_first(&[c"libGLESv2.so.2", c"libGLESv2.so", c"libMali.so"]);
        let libgbm = open_first(&[c"libgbm.so.1", c"libMali.so"]);
        if libegl.is_null() || libgles.is_null() || libgbm.is_null() {
            let err = unsafe { libc::dlerror() };
            let msg = if err.is_null() {
                std::borrow::Cow::Borrowed("unknown error")
            } else {
                unsafe { CStr::from_ptr(err) }.to_string_lossy()
            };
            die!("cannot load EGL/GLES/GBM: {msg}");
        }
        let eglGetProcAddress: unsafe extern "C" fn(*const c_char) -> *mut c_void =
            need(dlsym(libegl, c"eglGetProcAddress"), c"eglGetProcAddress");
        let ext = |name: &CStr| unsafe { eglGetProcAddress(name.as_ptr()) };
        let gl = |name: &CStr| {
            let address = dlsym(libgles, name);
            if address.is_null() { ext(name) } else { address }
        };
        let egl = |name: &CStr| dlsym(libegl, name);
        let gbm = |name: &CStr| dlsym(libgbm, name);
        let fence = [c"eglCreateSyncKHR", c"eglClientWaitSyncKHR", c"eglDestroySyncKHR"];
        if fence.iter().any(|name| ext(name).is_null()) {
            die!("EGL fence sync missing");
        }
        if ext(c"eglCreateImageKHR").is_null() || ext(c"glEGLImageTargetTexture2DOES").is_null() {
            die!("EGLImage extensions missing");
        }
        unsafe {
            Api {
                libgles: libgles as usize,
                eglGetProcAddress,
                eglGetDisplay: need(egl(c"eglGetDisplay"), c"eglGetDisplay"),
                eglGetPlatformDisplayEXT: function(ext(c"eglGetPlatformDisplayEXT")),
                eglInitialize: need(egl(c"eglInitialize"), c"eglInitialize"),
                eglBindAPI: need(egl(c"eglBindAPI"), c"eglBindAPI"),
                eglChooseConfig: need(egl(c"eglChooseConfig"), c"eglChooseConfig"),
                eglCreateContext: need(egl(c"eglCreateContext"), c"eglCreateContext"),
                eglMakeCurrent: need(egl(c"eglMakeCurrent"), c"eglMakeCurrent"),
                eglGetError: need(egl(c"eglGetError"), c"eglGetError"),
                eglQueryString: need(egl(c"eglQueryString"), c"eglQueryString"),
                eglCreateImageKHR: need(ext(c"eglCreateImageKHR"), c"eglCreateImageKHR"),
                eglCreateSyncKHR: need(ext(c"eglCreateSyncKHR"), c"eglCreateSyncKHR"),
                eglClientWaitSyncKHR: need(ext(c"eglClientWaitSyncKHR"), c"eglClientWaitSyncKHR"),
                eglDestroySyncKHR: need(ext(c"eglDestroySyncKHR"), c"eglDestroySyncKHR"),

                gbm_create_device: need(gbm(c"gbm_create_device"), c"gbm_create_device"),
                gbm_bo_create: need(gbm(c"gbm_bo_create"), c"gbm_bo_create"),
                gbm_bo_get_fd: need(gbm(c"gbm_bo_get_fd"), c"gbm_bo_get_fd"),
                gbm_bo_get_stride: need(gbm(c"gbm_bo_get_stride"), c"gbm_bo_get_stride"),
                gbm_bo_get_modifier: function(gbm(c"gbm_bo_get_modifier")),
                gbm_bo_get_offset: function(gbm(c"gbm_bo_get_offset")),

                glEGLImageTargetTexture2DOES: need(
                    ext(c"glEGLImageTargetTexture2DOES"),
                    c"glEGLImageTargetTexture2DOES",
                ),
                glGenTextures: need(gl(c"glGenTextures"), c"glGenTextures"),
                glBindTexture: need(gl(c"glBindTexture"), c"glBindTexture"),
                glTexParameteri: need(gl(c"glTexParameteri"), c"glTexParameteri"),
                glGenFramebuffers: need(gl(c"glGenFramebuffers"), c"glGenFramebuffers"),
                glBindFramebuffer: need(gl(c"glBindFramebuffer"), c"glBindFramebuffer"),
                glFramebufferTexture2D: need(gl(c"glFramebufferTexture2D"), c"glFramebufferTexture2D"),
                glGenRenderbuffers: need(gl(c"glGenRenderbuffers"), c"glGenRenderbuffers"),
                glBindRenderbuffer: need(gl(c"glBindRenderbuffer"), c"glBindRenderbuffer"),
                glRenderbufferStorage: need(gl(c"glRenderbufferStorage"), c"glRenderbufferStorage"),
                glFramebufferRenderbuffer: need(gl(c"glFramebufferRenderbuffer"), c"glFramebufferRenderbuffer"),
                glFramebufferTexture2DMultisampleEXT: function(gl(c"glFramebufferTexture2DMultisampleEXT")),
                glRenderbufferStorageMultisampleEXT: function(gl(c"glRenderbufferStorageMultisampleEXT")),
                glGetIntegerv: need(gl(c"glGetIntegerv"), c"glGetIntegerv"),
                glGetString: need(gl(c"glGetString"), c"glGetString"),
                glCheckFramebufferStatus: need(gl(c"glCheckFramebufferStatus"), c"glCheckFramebufferStatus"),
                glFlush: need(gl(c"glFlush"), c"glFlush"),
                glFinish: need(gl(c"glFinish"), c"glFinish"),
            }
        }
    }

    /// The address of a GLES function, for Flutter's engine.
    pub fn proc_address(&self, name: *const c_char) -> *mut c_void {
        let address = unsafe { libc::dlsym(self.libgles as *mut c_void, name) };
        if address.is_null() { unsafe { (self.eglGetProcAddress)(name) } } else { address }
    }

    /// A GL string such as GL_RENDERER, or "" when the driver has none.
    pub fn string(&self, name: GLenum) -> String {
        let s = unsafe { (self.glGetString)(name) };
        if s.is_null() { String::new() } else { unsafe { CStr::from_ptr(s) }.to_string_lossy().into_owned() }
    }
}
