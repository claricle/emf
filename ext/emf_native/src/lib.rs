//! Magnus binding over the gem's own EMF framing core.
//!
//! The gem has one core and two native shapes. `emf-rs/crates/eikogram-emf-ffi` is the C
//! ABI over `emf-core`; the platform gems ship it as a cdylib that
//! `lib/eikogram/emf/native/loader.rb` opens through Fiddle. This extension links the
//! same crate into the process instead and publishes it as `Eikogram::Emf::NativeEngine`,
//! so a source install needs no prebuilt library and no platform manifest.
//! Both lanes call the same snapshot encoders, so their snapshot bytes are
//! identical by construction — only the transport differs (a copied Ruby String
//! here, a dlopen'd buffer view there).
//!
//! Parsed documents stay in Rust, keyed by a monotonic id Ruby holds for the
//! life of one parse; no pointer crosses the boundary. Every fallible operation
//! reports `[status, payload, detail]` rather than raising, so
//! `lib/eikogram/emf/native/magnus_loader.rb` owns the mapping onto the gem's error
//! contract (format error, resource limit, internal error). `detail` is a
//! typed `Eikogram::Emf::NativeEngine::Detail` value object, `nil` when there is none.

use std::{
    collections::HashMap,
    mem::size_of,
    ptr, slice,
    sync::{Mutex, OnceLock},
};

use eikogram_emf_ffi::{
    emf_buffer_free, emf_buffer_view, emf_document_emf_plus_snapshot_v1, emf_document_free,
    emf_document_info, emf_document_snapshot, emf_document_snapshot_v3, emf_error_free,
    emf_error_resource_view, emf_error_view, emf_parse, emf_record_bytes, emf_wmf_document_free,
    emf_wmf_document_info, emf_wmf_document_snapshot, emf_wmf_parse, emf_wmf_record_bytes,
    emf_wmf_rejection, EmfBuffer, EmfDocument, EmfError, EmfErrorInfo, EmfInfo,
    EmfPlusSnapshotOptions, EmfResourceInfo, WmfDocument, EMF_ABI_VERSION, EMF_OK,
    EMF_PLUS_SNAPSHOT_VERSION_2,
};
use magnus::{function, method, prelude::*, Error, RArray, RString, Ruby, Symbol, Value};

/// ABI version of the eikogram-emf-ffi surface this extension was built against.
const ABI_VERSION: i32 = EMF_ABI_VERSION as i32;

/// The nested EMF+ snapshot as the gem reads it (emf-plus-snapshot-v1.md):
/// version 2 frames each comment on its own, recovering from malformed framing
/// like the Ruby framer, and types SetTSClip (family 0x106). The same request
/// `lib/eikogram/emf/native/emf_plus_loader.rb` makes, so both lanes decode one schema.
const EMF_PLUS_OPTIONS: EmfPlusSnapshotOptions = EmfPlusSnapshotOptions {
    struct_size: size_of::<EmfPlusSnapshotOptions>() as u32,
    version: EMF_PLUS_SNAPSHOT_VERSION_2,
    max_output_bytes: 1 << 30,
};

/// An owned eikogram-emf-ffi handle, released through the ABI that produced it.
enum Handle {
    Emf(*mut EmfDocument),
    Wmf(*mut WmfDocument),
}

// Each handle is owned by the registry alone, and every eikogram-emf-ffi read takes an
// exclusive `&self` borrow through the registry lock, so moving one to the
// thread that will read it is sound.
unsafe impl Send for Handle {}

impl Drop for Handle {
    fn drop(&mut self) {
        match self {
            Handle::Emf(document) => unsafe { emf_document_free(*document) },
            Handle::Wmf(document) => unsafe { emf_wmf_document_free(*document) },
        }
    }
}

#[derive(Default)]
struct Registry {
    next_id: u64,
    documents: HashMap<u64, Handle>,
}

/// Documents live in a process-wide registry: Ruby holds an id, never a pointer.
fn registry() -> &'static Mutex<Registry> {
    static REGISTRY: OnceLock<Mutex<Registry>> = OnceLock::new();
    REGISTRY.get_or_init(|| Mutex::new(Registry::default()))
}

/// Runs `body` under the registry lock. A poisoned lock still owns live handles,
/// so it is recovered rather than propagated.
fn locked<T>(body: impl FnOnce(&mut Registry) -> T) -> T {
    let mut guard = registry()
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    body(&mut guard)
}

/// One parsed document, inserted and given its id.
fn insert(handle: Handle) -> u64 {
    locked(|registry| {
        registry.next_id += 1;
        let id = registry.next_id;
        registry.documents.insert(id, handle);
        id
    })
}

/// The handle for `id`, or an ArgumentError when Ruby asks for one it does not hold.
fn with_document<T>(ruby: &Ruby, id: i64, body: impl FnOnce(&Handle) -> T) -> Result<T, Error> {
    let id = u64::try_from(id).unwrap_or(0);
    locked(|registry| registry.documents.get(&id).map(body)).ok_or_else(|| {
        Error::new(
            ruby.exception_arg_error(),
            format!("unknown native document id {id}"),
        )
    })
}

fn info_struct() -> EmfInfo {
    EmfInfo {
        struct_size: size_of::<EmfInfo>() as u32,
        version: EMF_ABI_VERSION,
        ..EmfInfo::default()
    }
}

/// The error detail eikogram-emf-ffi reports, read out of an owned handle before freeing it.
///
/// Exposed to Ruby as `Eikogram::Emf::NativeEngine::Detail`: the message plus, on a
/// resource failure, the resource kind, its limit and the requested amount.
#[magnus::wrap(class = "Eikogram::Emf::NativeEngine::Detail", free_immediately, size)]
struct Detail {
    message: Vec<u8>,
    resource: Option<(u32, u64, u64)>,
}

impl Detail {
    /// The eikogram-emf-ffi error message.
    fn message(ruby: &Ruby, rb_self: &Detail) -> RString {
        let message = String::from_utf8_lossy(&rb_self.message);
        ruby.str_new(&message)
    }

    /// The resource kind whose limit was exceeded (`:input_bytes`,
    /// `:record_bytes`, `:record_count`, `:allocated_bytes`, `:work_units` or
    /// `:output_bytes`), or `nil` when the failure is not a resource limit.
    fn resource(ruby: &Ruby, rb_self: &Detail) -> Option<Symbol> {
        let (code, _, _) = rb_self.resource?;
        let name = match code {
            1 => "input_bytes",
            2 => "record_bytes",
            3 => "record_count",
            4 => "allocated_bytes",
            5 => "work_units",
            6 => "output_bytes",
            _ => return None,
        };
        Some(ruby.to_symbol(name))
    }

    /// The exceeded limit, or `nil` when the failure is not a resource limit.
    fn limit(&self) -> Option<i64> {
        self.resource.map(|(_, limit, _)| saturate(limit))
    }

    /// The requested amount, or `nil` when the failure is not a resource limit.
    fn actual(&self) -> Option<i64> {
        self.resource.map(|(_, _, actual)| saturate(actual))
    }
}

unsafe fn read_error(error: *mut EmfError) -> Option<Detail> {
    if error.is_null() {
        return None;
    }

    let mut info = EmfErrorInfo {
        struct_size: size_of::<EmfErrorInfo>() as u32,
        version: EMF_ABI_VERSION,
        status: 0,
        category: 0,
        has_offset: 0,
        reserved: 0,
        offset: 0,
        message: ptr::null(),
        message_length: 0,
    };
    let message = if emf_error_view(error, &mut info) == EMF_OK && !info.message.is_null() {
        slice::from_raw_parts(info.message, info.message_length as usize).to_vec()
    } else {
        Vec::new()
    };

    let mut resource = EmfResourceInfo {
        struct_size: size_of::<EmfResourceInfo>() as u32,
        version: EMF_ABI_VERSION,
        ..EmfResourceInfo::default()
    };
    let resource =
        if emf_error_resource_view(error, &mut resource) == EMF_OK && resource.resource != 0 {
            Some((resource.resource, resource.limit, resource.actual))
        } else {
            None
        };

    emf_error_free(error);
    Some(Detail { message, resource })
}

/// A u64 count as a Ruby Integer; counts beyond i64 are reported as i64::MAX
/// rather than wrapping to a negative limit.
fn saturate(value: u64) -> i64 {
    i64::try_from(value).unwrap_or(i64::MAX)
}

/// The lane's one reporting shape: `[status, payload, detail]`.
///
/// `payload` is a document id or a binary String, `detail` a `Detail` value
/// carrying the eikogram-emf-ffi message and, for a resource failure, the resource kind,
/// the limit and the requested amount. Both are nil where they do not apply.
unsafe fn outcome(
    ruby: &Ruby,
    status: i32,
    payload: Option<Value>,
    error: *mut EmfError,
) -> Result<RArray, Error> {
    let detail = read_error(error);
    let array = ruby.ary_new_capa(3);
    array.push(status)?;
    match payload {
        Some(value) => array.push(value)?,
        None => array.push(ruby.qnil())?,
    }
    match detail {
        Some(detail) => array.push(detail)?,
        None => array.push(ruby.qnil())?,
    }
    Ok(array)
}

/// Copies an owned eikogram-emf-ffi buffer into a binary Ruby String and frees it.
unsafe fn read_buffer(ruby: &Ruby, buffer: *mut EmfBuffer) -> Result<RString, Error> {
    if buffer.is_null() {
        return Err(Error::new(
            ruby.exception_runtime_error(),
            "eikogram-emf-ffi returned no buffer",
        ));
    }

    let mut data = ptr::null();
    let mut length = 0;
    let status = emf_buffer_view(buffer, &mut data, &mut length);
    let string = if status == EMF_OK {
        let bytes: &[u8] = if length == 0 {
            &[]
        } else {
            slice::from_raw_parts(data, length as usize)
        };
        Ok(ruby.str_from_slice(bytes))
    } else {
        Err(Error::new(
            ruby.exception_runtime_error(),
            format!("eikogram-emf-ffi buffer view failed (status {status})"),
        ))
    };
    emf_buffer_free(buffer);
    string
}

/// Runs an eikogram-emf-ffi call that reports through a buffer handle, and returns its
/// bytes as the payload of an `[status, payload, detail]` triple.
unsafe fn buffer_call(
    ruby: &Ruby,
    call: impl FnOnce(*mut *mut EmfBuffer, *mut *mut EmfError) -> i32,
) -> Result<RArray, Error> {
    let mut buffer: *mut EmfBuffer = ptr::null_mut();
    let mut error: *mut EmfError = ptr::null_mut();
    let status = call(&mut buffer, &mut error);
    if status != EMF_OK {
        return outcome(ruby, status, None, error);
    }

    let payload = read_buffer(ruby, buffer)?;
    outcome(ruby, EMF_OK, Some(payload.as_value()), error)
}

/// ABI version of the framing surface this extension wraps; Ruby refuses the
/// lane when it is not the version its loader was written against.
fn abi_version() -> i32 {
    ABI_VERSION
}

/// Parses an EMF (or EMF+) metafile: `[0, document id, nil]`.
fn parse_document(ruby: &Ruby, bytes: RString) -> Result<RArray, Error> {
    let data = bytes.to_bytes();
    let mut document: *mut EmfDocument = ptr::null_mut();
    let mut error: *mut EmfError = ptr::null_mut();
    // A NULL limits pointer selects the core's defaults, exactly as the Fiddle
    // lane passes 0: the gem's own ResourceLimits::preflight owns admission.
    let status = unsafe {
        emf_parse(
            data.as_ptr(),
            data.len() as u64,
            ptr::null(),
            &mut document,
            &mut error,
        )
    };
    if status != EMF_OK {
        return unsafe { outcome(ruby, status, None, error) };
    }

    let id = insert(Handle::Emf(document));
    unsafe { outcome(ruby, EMF_OK, Some(ruby.into_value(id)), error) }
}

/// Parses a WMF metafile into a separate handle kind: `[0, document id, nil]`.
fn wmf_parse_document(ruby: &Ruby, bytes: RString) -> Result<RArray, Error> {
    let data = bytes.to_bytes();
    let mut document: *mut WmfDocument = ptr::null_mut();
    let mut error: *mut EmfError = ptr::null_mut();
    let status = unsafe {
        emf_wmf_parse(
            data.as_ptr(),
            data.len() as u64,
            ptr::null(),
            &mut document,
            &mut error,
        )
    };
    if status != EMF_OK {
        return unsafe { outcome(ruby, status, None, error) };
    }

    let id = insert(Handle::Wmf(document));
    unsafe { outcome(ruby, EMF_OK, Some(ruby.into_value(id)), error) }
}

/// 1 for an EMF document, 2 for a placeable WMF, 3 for a standard WMF — the
/// eikogram-emf-ffi format codes, which are also `Eikogram::Emf::Detector`'s.
fn document_kind(ruby: &Ruby, id: i64) -> Result<i64, Error> {
    with_document(ruby, id, |handle| match handle {
        Handle::Emf(_) => 1,
        Handle::Wmf(document) => {
            let mut info = info_struct();
            // A failed info read leaves the format at 0 (unknown), matching eikogram-emf-ffi.
            unsafe { emf_wmf_document_info(*document, &mut info) };
            i64::from(info.format)
        }
    })
}

/// Records after the header, matching `Eikogram::Emf::Metafile#records.length`.
fn record_count(ruby: &Ruby, id: i64) -> Result<i64, Error> {
    with_document(ruby, id, |handle| {
        let mut info = info_struct();
        let status = match handle {
            Handle::Emf(document) => unsafe { emf_document_info(*document, &mut info) },
            Handle::Wmf(document) => unsafe { emf_wmf_document_info(*document, &mut info) },
        };
        saturate(if status == EMF_OK {
            info.record_count
        } else {
            0
        })
    })
}

/// One record's original bytes: `[0, binary String, nil]`.
fn record_bytes(ruby: &Ruby, id: i64, index: i64) -> Result<RArray, Error> {
    let index = u64::try_from(index).unwrap_or(u64::MAX);
    with_document(ruby, id, |handle| match handle {
        Handle::Emf(document) => unsafe {
            buffer_call(ruby, |out_buffer, out_error| {
                emf_record_bytes(*document, index, out_buffer, out_error)
            })
        },
        Handle::Wmf(document) => unsafe {
            buffer_call(ruby, |out_buffer, out_error| {
                emf_wmf_record_bytes(*document, index, out_buffer, out_error)
            })
        },
    })?
}

/// The schema 2 snapshot (snapshot-v2.md): `[0, binary String, nil]`.
fn document_snapshot(ruby: &Ruby, id: i64) -> Result<RArray, Error> {
    with_document(ruby, id, |handle| match handle {
        Handle::Emf(document) => unsafe {
            buffer_call(ruby, |out_buffer, out_error| {
                emf_document_snapshot(*document, out_buffer, out_error)
            })
        },
        // The WMF snapshot has its own schema (WMFS); an EMF document is not one.
        Handle::Wmf(_) => Err(Error::new(
            ruby.exception_arg_error(),
            "not an EMF document",
        )),
    })?
}

/// The schema 3 snapshot (snapshot-v3.md): `[0, binary String, nil]`.
fn document_snapshot_v3(ruby: &Ruby, id: i64) -> Result<RArray, Error> {
    with_document(ruby, id, |handle| match handle {
        Handle::Emf(document) => unsafe {
            buffer_call(ruby, |out_buffer, out_error| {
                emf_document_snapshot_v3(*document, out_buffer, out_error)
            })
        },
        Handle::Wmf(_) => Err(Error::new(
            ruby.exception_arg_error(),
            "not an EMF document",
        )),
    })?
}

/// The nested EMF+ snapshot (EPSN, emf-plus-snapshot-v1.md): `[0, binary String, nil]`.
///
/// Independent of the outer snapshot version: it reports the EMF+ records the
/// EMR_COMMENT records carry, which the outer tables only point at.
fn emf_plus_snapshot(ruby: &Ruby, id: i64) -> Result<RArray, Error> {
    with_document(ruby, id, |handle| match handle {
        Handle::Emf(document) => unsafe {
            buffer_call(ruby, |out_buffer, out_error| {
                emf_document_emf_plus_snapshot_v1(
                    *document,
                    &EMF_PLUS_OPTIONS,
                    // NULL limits select the core's defaults, as the Fiddle lane
                    // passes 0; the gem's own ResourceLimits owns admission.
                    ptr::null(),
                    out_buffer,
                    out_error,
                )
            })
        },
        // An EMF+ stream is nested in EMF comments; a WMF document carries none.
        Handle::Wmf(_) => Err(Error::new(
            ruby.exception_arg_error(),
            "not an EMF document",
        )),
    })?
}

/// The WMFS v1 snapshot: `[0, binary String, nil]`.
fn wmf_snapshot(ruby: &Ruby, id: i64) -> Result<RArray, Error> {
    with_document(ruby, id, |handle| match handle {
        Handle::Wmf(document) => unsafe {
            buffer_call(ruby, |out_buffer, out_error| {
                emf_wmf_document_snapshot(*document, out_buffer, out_error)
            })
        },
        Handle::Emf(_) => Err(Error::new(ruby.exception_arg_error(), "not a WMF document")),
    })?
}

/// The WMFR v1 first rejection under the Ruby WMF contract, for an input the
/// core refused: `[0, binary String, nil]`.
fn wmf_rejection(
    ruby: &Ruby,
    bytes: RString,
    max_input_bytes: i64,
    max_records: i64,
) -> Result<RArray, Error> {
    let data = bytes.to_bytes();
    let max_input_bytes = u64::try_from(max_input_bytes).unwrap_or(u64::MAX);
    let max_records = u64::try_from(max_records).unwrap_or(u64::MAX);
    unsafe {
        buffer_call(ruby, |out_buffer, out_error| {
            emf_wmf_rejection(
                data.as_ptr(),
                data.len() as u64,
                max_input_bytes,
                max_records,
                out_buffer,
                out_error,
            )
        })
    }
}

/// Releases a document. Unknown and already-freed ids are ignored, so Ruby's
/// `ensure` blocks stay idempotent.
fn document_free(id: i64) {
    let id = u64::try_from(id).unwrap_or(0);
    locked(|registry| registry.documents.remove(&id));
}

/// Declares the extension Ractor-safe.
///
/// The one piece of process-wide state is the document registry, and it is the
/// reason this is safe rather than the opposite: `registry()` is a
/// `OnceLock` around a `Mutex`, and *every* access to the documents or the id
/// counter — insert, lookup, the read a snapshot makes, release — runs under
/// that lock through `locked`, with a poisoned lock recovered instead of
/// propagated. Every other function is a pure function over its arguments, and
/// no Ruby object is ever stored in Rust. So concurrent Ractors serialize on
/// the registry exactly as concurrent threads do, and an id is only ever an
/// integer in Ruby's hands: a stale one answers the "unknown native document
/// id" ArgumentError instead of reaching freed memory.
///
/// CRuby gates extension methods behind this flag by default; magnus 0.9 does
/// not expose `RB_EXT_RACTOR_SAFE`, so the rb-sys binding is called directly.
/// It has to run before the first `define_method`-family call of the init.
/// The symbol is in every Ruby this gem supports (it ships since 3.0).
fn declare_ractor_safe() {
    unsafe { rb_sys::rb_ext_ractor_safe(true) };
}

#[magnus::init]
fn init(ruby: &Ruby) -> Result<(), Error> {
    declare_ractor_safe();

    let eikogram = ruby.define_module("Eikogram")?;
    let module = eikogram.define_module("Emf")?;
    let engine = module.define_module("NativeEngine")?;
    engine.define_module_function("abi_version", function!(abi_version, 0))?;
    engine.define_module_function("parse_document", function!(parse_document, 1))?;
    engine.define_module_function("wmf_parse_document", function!(wmf_parse_document, 1))?;
    engine.define_module_function("document_kind", function!(document_kind, 1))?;
    engine.define_module_function("record_count", function!(record_count, 1))?;
    engine.define_module_function("record_bytes", function!(record_bytes, 2))?;
    engine.define_module_function("document_snapshot", function!(document_snapshot, 1))?;
    engine.define_module_function("document_snapshot_v3", function!(document_snapshot_v3, 1))?;
    engine.define_module_function("emf_plus_snapshot", function!(emf_plus_snapshot, 1))?;
    engine.define_module_function("wmf_snapshot", function!(wmf_snapshot, 1))?;
    engine.define_module_function("wmf_rejection", function!(wmf_rejection, 3))?;
    engine.define_module_function("document_free", function!(document_free, 1))?;

    let detail = engine.define_class("Detail", ruby.class_object())?;
    detail.define_method("message", method!(Detail::message, 0))?;
    detail.define_method("resource", method!(Detail::resource, 0))?;
    detail.define_method("limit", method!(Detail::limit, 0))?;
    detail.define_method("actual", method!(Detail::actual, 0))?;
    Ok(())
}
