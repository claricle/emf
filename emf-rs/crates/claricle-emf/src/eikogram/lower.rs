//! The lowering: a VIM drawing onto the claricle-emf model, in the reference
//! translation's exact record order. The VIM items carry every resolved
//! value; this walk emits records mechanically — the shared-GDI run per
//! drawn item, the canvas prelude, and the EOF.

use eikogram::{
    ArcKind, DeviceBrush, DevicePaint, DevicePoint, DeviceRect, Draw, DrawBody, Drawing,
    FigurePaint, Item, PathDraw, PathProgram, Provenance, ShapeKind, TextDraw,
};

use super::fingerprint::sha256_hex;
use super::hint;
use super::lower_raster as raster;
use super::wire;

/// A lowering failure: a value the wire model cannot express.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum LoweringFailure {
    /// A raster payload the DIB/PNG machinery refuses.
    Raster(String),
    /// A framed record exceeded the wire size field.
    SizeOverflow,
}

impl std::fmt::Display for LoweringFailure {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            LoweringFailure::Raster(message) => write!(f, "raster payload: {message}"),
            LoweringFailure::SizeOverflow => write!(f, "record payload exceeds the size field"),
        }
    }
}

/// The record walk state: the monotonically allocating object table
/// (1-indexed, no reuse), the defined pattern handles, and the collected
/// records.
struct Lowerer {
    next_handle: u32,
    pattern_handles: std::collections::HashMap<String, u32>,
    records: Vec<crate::RecordData>,
    /// The pending drawing provenance; the next drawn-run record of the
    /// provenance families emits its comment immediately before itself.
    pending_provenance: Option<Provenance>,
    /// The currently selected shared font handle (adjacent runs with
    /// identical font state reuse it; the deletion lands after the last).
    text_font: Option<u32>,
}

/// The record families a provenance comment attaches to.
fn provenance_kind(record: &crate::RecordData) -> bool {
    matches!(record, crate::RecordData::Bitmap(bitmap)
        if matches!(bitmap.record_type(), 76 | 87 | 81))
        || matches!(record, crate::RecordData::Polyline { .. })
}

impl Lowerer {
    fn allocate(&mut self) -> u32 {
        let handle = self.next_handle;
        self.next_handle += 1;
        handle
    }

    fn emit(&mut self, record: crate::RecordData) {
        self.records.push(record);
    }

    /// Emits a drawn-run record; when a provenance payload is pending and
    /// the record is of a provenance family, the comment record (carrying
    /// the payload and the record's fingerprint) is emitted first.
    fn emit_drawn(&mut self, record: crate::RecordData) {
        if provenance_kind(&record) {
            if let Some(provenance) = self.pending_provenance.take() {
                let bytes = wire::record_bytes(&record);
                let fingerprint = sha256_hex(&bytes);
                let data = hint::encode(&fingerprint, &provenance);
                self.emit(crate::RecordData::Comment { data });
            }
        }
        self.emit(record);
    }
}

/// Lowers a drawing into EMF bytes: the header, the record walk, and the
/// wire framing (validated through claricle-emf's checked parse and finalized
/// by claricle-emf's serializer).
///
/// # Errors
///
/// Fails on raster payloads the DIB/PNG machinery refuses or on records
/// the wire size field cannot express.
pub fn drawing_to_emf(drawing: &Drawing) -> Result<Vec<u8>, LoweringFailure> {
    let mut lowerer = Lowerer {
        next_handle: 1,
        pattern_handles: std::collections::HashMap::new(),
        records: Vec::new(),
        pending_provenance: None,
        text_font: None,
    };
    lowerer.walk(drawing);
    let n_handles = lowerer.next_handle;
    let header = header_bytes(
        drawing,
        u32::try_from(lowerer.records.len() + 1).unwrap_or(u32::MAX),
        n_handles,
    );
    wire::frame_document(&header, &lowerer.records).map_err(|failure| match failure {
        super::wire::FrameFailure::SizeOverflow | super::wire::FrameFailure::Unsupported => {
            LoweringFailure::SizeOverflow
        }
        other => LoweringFailure::Raster(other.to_string()),
    })
}

fn header_bytes(drawing: &Drawing, n_records: u32, n_handles: u32) -> Vec<u8> {
    let canvas = &drawing.canvas;
    // The reference header builder: bounds from the preamble anchor (the
    // header translate group's negated offsets), the frame from the 96-dpi
    // device mapping, and the canvas dimensions truncated to integers.
    let bounds = if canvas.degenerate_y_repair {
        // The legacy broken-Y canonical equivalent.
        crate::Rect {
            left: -1,
            top: -1,
            right: trunc_i32(canvas.width) - 2,
            bottom: trunc_i32(canvas.height) - 2,
        }
    } else {
        let min_x = -canvas.preamble.tx;
        let min_y = -canvas.preamble.ty;
        crate::Rect {
            left: trunc_i32(min_x),
            top: trunc_i32(min_y),
            right: trunc_i32(min_x + canvas.width),
            bottom: trunc_i32(min_y + canvas.height),
        }
    };
    let units_per_pixel = 100.0 * 25.4 / 96.0;
    let frame = crate::Rect {
        left: trunc_i32(f64::from(bounds.left) * units_per_pixel),
        top: trunc_i32(f64::from(bounds.top) * units_per_pixel),
        right: trunc_i32(f64::from(bounds.right) * units_per_pixel),
        bottom: trunc_i32(f64::from(bounds.bottom) * units_per_pixel),
    };
    let px_per_mm = 96.0 / 25.4;
    let mut out = Vec::with_capacity(88);
    let word = |out: &mut Vec<u8>, value: u32| out.extend_from_slice(&value.to_le_bytes());
    word(&mut out, 1); // i_type: EMR_HEADER
    word(&mut out, 88); // n_size
    for value in [bounds.left, bounds.top, bounds.right, bounds.bottom] {
        word(&mut out, value as u32);
    }
    for value in [frame.left, frame.top, frame.right, frame.bottom] {
        word(&mut out, value as u32);
    }
    word(&mut out, 0x464D_4520); // signature " EMF"
    word(&mut out, 0x0001_0000); // version
    word(&mut out, 0); // n_bytes (the reference placeholder, written verbatim)
    word(&mut out, n_records);
    out.extend_from_slice(&(n_handles as u16).to_le_bytes());
    out.extend_from_slice(&0u16.to_le_bytes()); // s_reserved
    word(&mut out, 0); // n_description
    word(&mut out, 0); // off_description
    word(&mut out, 0); // n_pal_entries
    word(&mut out, trunc_i32(canvas.width) as u32);
    word(&mut out, trunc_i32(canvas.height) as u32);
    word(&mut out, trunc_i32(canvas.width / px_per_mm) as u32);
    word(&mut out, trunc_i32(canvas.height / px_per_mm) as u32);
    out
}

fn trunc_i32(value: f64) -> i32 {
    // The reference truncates toward zero through Ruby's Float#to_i.
    let truncated = value.trunc();
    if truncated >= 2_147_483_647.0 {
        i32::MAX
    } else if truncated <= -2_147_483_648.0 {
        i32::MIN
    } else {
        truncated as i32
    }
}

impl Lowerer {
    fn walk(&mut self, drawing: &Drawing) {
        let scale = drawing.canvas.scale;
        if scale > 1 {
            // The mapping prelude: anisotropic mode with the
            // device-per-unit factor, so readers divide scaled
            // coordinates back out.
            self.emit(crate::RecordData::SetMapMode { map_mode: 8 });
            self.emit(crate::RecordData::SetWindowExtEx {
                extent: crate::Size {
                    cx: scale as i32,
                    cy: scale as i32,
                },
            });
            self.emit(crate::RecordData::SetViewportExtEx {
                extent: crate::Size { cx: 1, cy: 1 },
            });
        }
        let base_scale = scale;
        for (index, item) in drawing.items.iter().enumerate() {
            // A shared font state survives only across adjacent
            // continuation runs; anything else ends the lifetime.
            let next_continues = matches!(
                drawing.items.get(index + 1),
                Some(Item::Draw(Draw {
                    body: DrawBody::Text(TextDraw {
                        font_continuation: true,
                        ..
                    }),
                    ..
                }))
            );
            // A clip scope survives across adjacent joined runs: the run
            // that opens the bracket defers its RestoreDC to the chain's
            // last joined run.
            let next_joins = matches!(
                drawing.items.get(index + 1),
                Some(Item::Draw(Draw {
                    clip_join: true,
                    ..
                }))
            );
            self.item(item, base_scale, next_continues, next_joins);
        }
        if let Some(handle) = self.text_font.take() {
            self.emit(crate::RecordData::DeleteObject { ih_object: handle });
        }
        self.emit(wire::eof());
    }

    fn item(&mut self, item: &Item, base_scale: u64, next_continues: bool, next_joins: bool) {
        match item {
            Item::GroupOpen { transform } => {
                self.emit(crate::RecordData::SaveDc);
                // The reference emits the world transform for every group,
                // including identity ones, so readers rebuild the wrapper.
                self.emit(crate::RecordData::SetWorldTransform {
                    xform: xform_of(transform),
                });
            }
            Item::GroupClose => {
                self.emit(crate::RecordData::RestoreDc { saved_dc: -1 });
            }
            Item::StatePush => self.emit(crate::RecordData::SaveDc),
            Item::StatePop => self.emit(crate::RecordData::RestoreDc { saved_dc: -1 }),
            Item::ClipRectangle(rect) => {
                self.emit(crate::RecordData::IntersectClipRect {
                    clip: rect_of(*rect),
                });
            }
            Item::ClipReset => {
                self.emit(crate::RecordData::ExtSelectClipRgn {
                    region_mode: 5,
                    region: None,
                });
            }
            Item::ClipFromPath => {
                self.emit(crate::RecordData::SelectClipPath { region_mode: 5 });
            }
            Item::DefineRasterPattern(def) => {
                let dib = match raster::pattern_dib(&def.raster, def.width, def.height) {
                    Ok(dib) => dib,
                    Err(message) => {
                        // An undecodable payload contributes no resource;
                        // the lowering reports it through the gate.
                        let _ = message;
                        Vec::new()
                    }
                };
                let handle = self.allocate();
                self.emit(crate::RecordData::Bitmap(
                    crate::BitmapRecord::CreateDibPatternBrushPt {
                        ih_brush: handle,
                        usage: 0,
                        buffers: raster::brush_buffers(&dib),
                    },
                ));
                self.pattern_handles.insert(def.id.to_string(), handle);
            }
            Item::DefineClip(_) | Item::DefineHatchPattern(_) => {
                // Definitions without device records: referenced clips and
                // hatch fills carry their geometry through the runs that
                // use them.
            }
            Item::Draw(draw) => self.draw(draw, base_scale, next_continues, next_joins),
        }
    }

    fn draw(&mut self, draw: &Draw, base_scale: u64, next_continues: bool, next_joins: bool) {
        // The complete-run GDI lifecycle: state push, miter, pen, brush,
        // clip intersect, the run, deletes, state pop.
        if draw.clip_bracket.is_some() {
            self.emit(crate::RecordData::SaveDc);
        }
        let paint = draw.device_paint.clone().unwrap_or(DevicePaint {
            pen: None,
            brush: None,
            miter_limit: None,
        });
        if let Some(limit) = paint.miter_limit {
            self.emit(crate::RecordData::SetMiterLimit {
                miter_limit: crate::Float32::from_f32(limit),
            });
        }
        let mut pen_handle = None;
        if let Some(pen) = &paint.pen {
            let handle = self.allocate();
            self.emit(crate::RecordData::CreatePen {
                ih_pen: handle,
                pen_style: pen.style,
                width: point_of(pen.width),
                color: color_of(pen.color),
            });
            self.emit(crate::RecordData::SelectObject { ih_object: handle });
            pen_handle = Some(handle);
        }
        let mut brush_handle = None;
        if let Some(brush) = &paint.brush {
            match brush {
                DeviceBrush::Solid { style, color } => {
                    let handle = self.allocate();
                    self.emit(crate::RecordData::CreateBrushIndirect {
                        ih_brush: handle,
                        brush_style: *style,
                        color: color_of(*color),
                        brush_hatch: 0,
                    });
                    self.emit(crate::RecordData::SelectObject { ih_object: handle });
                    brush_handle = Some(handle);
                }
                DeviceBrush::Pattern { id } => {
                    // Definition brushes stay defined: the run selects the
                    // pattern's handle without deleting it.
                    if let Some(handle) = self.pattern_handles.get(id).copied() {
                        self.emit(crate::RecordData::SelectObject { ih_object: handle });
                    }
                }
            }
        }
        if let Some(clip) = draw.clip_bracket {
            self.emit(crate::RecordData::IntersectClipRect {
                clip: rect_of(clip),
            });
        }
        let mut scale_bracket = false;
        if let Some(fine) = draw.scale {
            // The finer-mapping bracket: extents stay outside the saved
            // drawing state, so the canvas mapping is restored explicitly.
            scale_bracket = true;
            self.emit(crate::RecordData::SaveDc);
            self.emit(crate::RecordData::SetWindowExtEx {
                extent: crate::Size {
                    cx: fine as i32,
                    cy: fine as i32,
                },
            });
        }
        let mut transform_bracket = false;
        if let Some(matrix) = draw.world_transform {
            if draw.clip_bracket.is_none() && !scale_bracket {
                // The transformed run owns its state push.
                transform_bracket = true;
                self.emit(crate::RecordData::SaveDc);
            }
            self.emit(crate::RecordData::SetWorldTransform {
                xform: xform_of(&matrix),
            });
        }
        if let Some(origin) = draw.origin {
            self.emit(crate::RecordData::SaveDc);
            self.emit(crate::RecordData::SetViewportOrgEx {
                origin: point_of(origin),
            });
        }
        self.pending_provenance = draw.provenance.clone();
        match &draw.body {
            DrawBody::Text(_) => self.text(draw, next_continues),
            body => self.body(body, draw),
        }
        self.pending_provenance = None;
        if let Some(origin) = draw.origin {
            self.emit(crate::RecordData::SetViewportOrgEx {
                origin: crate::Point { x: 0, y: 0 },
            });
            let _ = origin;
            self.emit(crate::RecordData::RestoreDc { saved_dc: -1 });
        }
        if transform_bracket {
            self.emit(crate::RecordData::RestoreDc { saved_dc: -1 });
        }
        if scale_bracket {
            self.emit(crate::RecordData::SetWindowExtEx {
                extent: crate::Size {
                    cx: base_scale as i32,
                    cy: base_scale as i32,
                },
            });
            self.emit(crate::RecordData::RestoreDc { saved_dc: -1 });
        }
        if let Some(handle) = pen_handle {
            self.emit(crate::RecordData::DeleteObject { ih_object: handle });
        }
        if let Some(handle) = brush_handle {
            self.emit(crate::RecordData::DeleteObject { ih_object: handle });
        }
        // The scope's RestoreDC lands after the chain's last joined run:
        // the opening run defers it while a join follows; a joined run
        // closes the scope when no further join follows.
        let scope_open = draw.clip_bracket.is_some();
        if (scope_open || draw.clip_join) && !next_joins {
            self.emit(crate::RecordData::RestoreDc { saved_dc: -1 });
        }
    }

    fn body(&mut self, body: &DrawBody, draw: &Draw) {
        match body {
            DrawBody::Shape(shape) => self.shape(shape.kind, draw),
            DrawBody::Path(path) => self.path(path),
            DrawBody::Image(image) => self.image(image),
            DrawBody::Text(_) | DrawBody::BareRect(_) => {}
        }
    }

    fn shape(&mut self, kind: ShapeKind, draw: &Draw) {
        // Rect-family bounds derive from the resolved geometry; the
        // raster-fill form blits instead of outlining.
        let ShapeKind::Rect {
            x,
            y,
            width,
            height,
        } = kind
        else {
            match kind {
                ShapeKind::RoundedRect {
                    x,
                    y,
                    width,
                    height,
                    rx,
                    ry,
                } => {
                    self.emit_drawn(crate::RecordData::RoundRect {
                        bounds: rect_of(DeviceRect {
                            left: x as i64,
                            top: y as i64,
                            right: (x + width) as i64,
                            bottom: (y + height) as i64,
                        }),
                        corner: crate::Size {
                            cx: rx as i32,
                            cy: ry as i32,
                        },
                    });
                }
                ShapeKind::Ellipse { cx, cy, rx, ry } => {
                    self.emit_drawn(crate::RecordData::Ellipse {
                        bounds: rect_of(DeviceRect {
                            left: (cx - rx) as i64,
                            top: (cy - ry) as i64,
                            right: (cx + rx) as i64,
                            bottom: (cy + ry) as i64,
                        }),
                    });
                }
                ShapeKind::Rect { .. } => unreachable!("handled above"),
            }
            return;
        };
        let right = x + width;
        let bottom = y + height;
        let box_rect = rect_of(DeviceRect {
            left: x as i64,
            top: y as i64,
            right: right as i64,
            bottom: bottom as i64,
        });
        if raster_fill(draw) {
            // The rectangle's null-pen fallback would add a brush-coloured
            // outline; a source-free solid fill blits to keep the
            // fill-only boundary.
            self.emit_drawn(crate::RecordData::Bitmap(crate::BitmapRecord::BitBlt {
                transfer: crate::BitmapTransfer {
                    bounds: box_rect,
                    destination: crate::Point {
                        x: x as i32,
                        y: y as i32,
                    },
                    destination_extent: crate::Point {
                        x: width as i32,
                        y: height as i32,
                    },
                    source: source_default(),
                    buffers: crate::BitmapBuffers::default(),
                },
                raster_operation: 0x00F0_0021,
            }));
            return;
        }
        self.emit_drawn(crate::RecordData::Rectangle { bounds: box_rect });
    }

    fn path(&mut self, path: &PathDraw) {
        let Some(program) = path.program else {
            return;
        };
        let contours = contours(&path.geometry);
        match program {
            PathProgram::PolyBezier { prefix } => {
                let Some(first) = contours.first() else {
                    return;
                };
                let points = flat_points(first);
                if let Some(prefix) = prefix {
                    self.emit_drawn(crate::RecordData::MoveToEx {
                        origin: point_of(prefix),
                    });
                }
                let bounds = bounds_of(&points);
                self.emit_drawn(crate::RecordData::PolyBezier { bounds, points });
            }
            PathProgram::Polygon | PathProgram::Polyline => {
                let Some(first) = contours.first() else {
                    return;
                };
                let points = flat_points(first);
                let bounds = bounds_of(&points);
                self.emit_drawn(if matches!(program, PathProgram::Polygon) {
                    crate::RecordData::Polygon { bounds, points }
                } else {
                    crate::RecordData::Polyline { bounds, points }
                });
            }
            PathProgram::CurvesPerContour => {
                for contour in &contours {
                    let points = flat_points(contour);
                    let Some(first) = points.first().copied() else {
                        continue;
                    };
                    self.emit_drawn(crate::RecordData::MoveToEx { origin: first });
                    // The reference keeps the whole contour's bounds even
                    // though the record carries only the tail points.
                    let rest = points[1..].to_vec();
                    let bounds = bounds_of(&points);
                    self.emit_drawn(crate::RecordData::PolyBezierTo {
                        bounds,
                        points: rest,
                    });
                }
            }
            PathProgram::LineFromCurrent | PathProgram::CurveFromCurrent => {
                let Some(first) = contours.first() else {
                    return;
                };
                let points = flat_points(first);
                let Some(first_point) = points.first().copied() else {
                    return;
                };
                self.emit_drawn(crate::RecordData::MoveToEx {
                    origin: first_point,
                });
                // The reference bounds these continuation records by the
                // whole contour, not the carried tail.
                let rest = points[1..].to_vec();
                let bounds = bounds_of(&points);
                self.emit_drawn(if matches!(program, PathProgram::LineFromCurrent) {
                    crate::RecordData::PolylineTo {
                        bounds,
                        points: rest,
                    }
                } else {
                    crate::RecordData::PolyBezierTo {
                        bounds,
                        points: rest,
                    }
                });
            }
            PathProgram::MultiContour { closed } => {
                let mut counts = Vec::new();
                let mut all = Vec::new();
                for contour in &contours {
                    let points = flat_points(contour);
                    counts.push(points.len() as u32);
                    all.extend(points);
                }
                let bounds = bounds_of(&all);
                self.emit_drawn(if closed {
                    crate::RecordData::PolyPolygon {
                        bounds,
                        poly_counts: counts,
                        points: all,
                    }
                } else {
                    crate::RecordData::PolyPolyline {
                        bounds,
                        poly_counts: counts,
                        points: all,
                    }
                });
            }
            PathProgram::Figure {
                paint,
                pending,
                closed_regions,
            } => {
                self.emit(crate::RecordData::BeginPath);
                if closed_regions {
                    // The pending compound form: the reference lowers the
                    // whole contour set as one PolyPolygon inside the
                    // path bracket.
                    let mut counts = Vec::new();
                    let mut all = Vec::new();
                    for contour in &contours {
                        let points = flat_points(contour);
                        counts.push(points.len() as u32);
                        all.extend(points);
                    }
                    let bounds = bounds_of(&all);
                    self.emit(crate::RecordData::PolyPolygon {
                        bounds,
                        poly_counts: counts,
                        points: all,
                    });
                } else {
                    for contour in &contours {
                        let points = flat_points(contour);
                        self.figure_segments(contour, bounds_of(&points));
                    }
                }
                self.emit(crate::RecordData::EndPath);
                // The closed-region form is the pending branch by
                // construction, so only the segment walk paints.
                if !pending {
                    let mut combined = Vec::new();
                    for contour in &contours {
                        combined.extend(flat_points(contour));
                    }
                    let bounds = bounds_of(&combined);
                    self.emit(match paint {
                        FigurePaint::Fill => crate::RecordData::FillPath { bounds },
                        FigurePaint::Stroke => crate::RecordData::StrokePath { bounds },
                        FigurePaint::StrokeFill => crate::RecordData::StrokeAndFillPath { bounds },
                    });
                }
            }
            PathProgram::Segments => {
                for contour in &contours {
                    self.figure_segments(contour, bounds_of(&flat_points(contour)));
                }
            }
            PathProgram::Blit { extent } => {
                let Some(first) = contours.first() else {
                    return;
                };
                let points = flat_points(first);
                if points.len() < 3 {
                    return;
                }
                let (left, top) = (i64::from(points[0].x), i64::from(points[0].y));
                let (right, bottom) = (i64::from(points[2].x), i64::from(points[2].y));
                self.emit_drawn(crate::RecordData::Bitmap(crate::BitmapRecord::BitBlt {
                    transfer: crate::BitmapTransfer {
                        bounds: rect_of(DeviceRect {
                            left,
                            top,
                            right,
                            bottom,
                        }),
                        destination: crate::Point {
                            x: left as i32,
                            y: top as i32,
                        },
                        destination_extent: point_of(extent),
                        source: source_default(),
                        buffers: crate::BitmapBuffers::default(),
                    },
                    raster_operation: 0x00F0_0021,
                }));
            }
            PathProgram::Circular(arc) => {
                self.emit_drawn(crate::RecordData::MoveToEx {
                    origin: point_of(arc.prefix),
                });
                self.emit(crate::RecordData::SetArcDirection {
                    arc_direction: if arc.clockwise { 2 } else { 1 },
                });
                let record = match arc.kind {
                    ArcKind::Arc => crate::RecordData::Arc {
                        bounds: rect_of(arc.arc_box),
                        start: point_of(arc.start),
                        end: point_of(arc.end),
                    },
                    ArcKind::Chord => crate::RecordData::Chord {
                        bounds: rect_of(arc.arc_box),
                        start: point_of(arc.start),
                        end: point_of(arc.end),
                    },
                    ArcKind::Pie => crate::RecordData::Pie {
                        bounds: rect_of(arc.arc_box),
                        start: point_of(arc.start),
                        end: point_of(arc.end),
                    },
                };
                self.emit_drawn(record);
                self.emit_drawn(crate::RecordData::MoveToEx {
                    origin: point_of(arc.finish),
                });
            }
        }
    }

    /// The per-segment figure walk: moves and lines, cubic runs, closes.
    /// Each cubic run carries its contour's bounds (the reference's
    /// `PathFlattener::Result#bounds`).
    fn figure_segments(&mut self, contour: &eikogram::PathGeometry, contour_bounds: crate::Rect) {
        for segment in &contour.segments {
            match segment {
                eikogram::Segment::MoveTo { x, y } => {
                    self.emit_drawn(crate::RecordData::MoveToEx {
                        origin: crate::Point {
                            x: *x as i32,
                            y: *y as i32,
                        },
                    });
                }
                eikogram::Segment::LineTo { x, y } => {
                    self.emit_drawn(crate::RecordData::LineTo {
                        origin: crate::Point {
                            x: *x as i32,
                            y: *y as i32,
                        },
                    });
                }
                eikogram::Segment::CubicTo {
                    x1,
                    y1,
                    x2,
                    y2,
                    x,
                    y,
                } => {
                    let points = vec![
                        crate::Point {
                            x: *x1 as i32,
                            y: *y1 as i32,
                        },
                        crate::Point {
                            x: *x2 as i32,
                            y: *y2 as i32,
                        },
                        crate::Point {
                            x: *x as i32,
                            y: *y as i32,
                        },
                    ];
                    // The figure's cubic runs carry their contour bounds.
                    self.emit_drawn(crate::RecordData::PolyBezierTo {
                        bounds: contour_bounds,
                        points,
                    });
                }
                eikogram::Segment::ArcTo { .. } => {}
                eikogram::Segment::Close => self.emit(crate::RecordData::CloseFigure),
            }
        }
    }

    fn text(&mut self, draw: &Draw, next_continues: bool) {
        let DrawBody::Text(text) = &draw.body else {
            return;
        };
        let Some(run) = &text.device_run else {
            return;
        };
        if !text.font_continuation {
            let handle = self.allocate();
            let font = font_of(&run.font);
            self.emit(crate::RecordData::CreateFontIndirectW(Box::new(
                crate::FontRecord {
                    ih_object: handle,
                    font,
                },
            )));
            self.emit(crate::RecordData::SelectObject { ih_object: handle });
            self.emit(crate::RecordData::SetTextColor {
                color: color_of(text.color),
            });
            self.emit(crate::RecordData::SetTextAlign {
                text_align_mode: run.align,
            });
            self.text_font = Some(handle);
        }
        let units = wire::utf16_units(&text.content);
        let chars = text.content.chars().count();
        let text_bytes_len = units.len() * 2;
        let dx_pad = (4 - text_bytes_len % 4) % 4;
        self.emit_drawn(crate::RecordData::ExtTextOutW(crate::ExtTextOut {
            bounds: rect_of(run.bounds),
            graphics_mode: 2,
            ex_scale: crate::Float32::from_f32(1.0),
            ey_scale: crate::Float32::from_f32(1.0),
            reference: point_of(run.reference),
            options: 0,
            rectangle: Some(crate::Rect {
                left: 0,
                top: 0,
                right: 0,
                bottom: 0,
            }),
            text: units,
            dx: Some(vec![0u32; chars]),
            string_padding: Vec::new(),
            dx_padding: vec![0u8; dx_pad],
            dx_first: false,
            string_present: true,
        }));
        if !next_continues {
            if let Some(handle) = self.text_font.take() {
                self.emit(crate::RecordData::DeleteObject { ih_object: handle });
            }
        }
    }

    fn image(&mut self, image: &eikogram::ImageDraw) {
        let eikogram::ImageArrangement::Device {
            bounds,
            destination,
            extent,
        } = &image.arrangement
        else {
            return;
        };
        let dib = match raster::image_dib(&image.raster) {
            Ok(dib) => dib,
            Err(message) => {
                // An undecodable payload contributes no image; the parity
                // gate reports the divergence.
                let _ = message;
                Vec::new()
            }
        };
        let (width, height) = raster::dib_dims(&dib);
        self.emit_drawn(crate::RecordData::Bitmap(
            crate::BitmapRecord::StretchDibits {
                transfer: crate::DibTransfer {
                    bounds: rect_of(*bounds),
                    destination: point_of(*destination),
                    source: crate::Point { x: 0, y: 0 },
                    source_extent: crate::Point {
                        x: width as i32,
                        y: height as i32,
                    },
                    usage: 0,
                    buffers: raster::dib_buffers(&dib),
                },
                raster_operation: 0x00CC_0020,
                destination_extent: point_of(*extent),
            },
        ));
    }
}

/// The rect family's raster-fill form: an unrounded, unclipped, unpainted
/// stroke with a solid fill blits (the fill-only boundary).
fn raster_fill(draw: &Draw) -> bool {
    let is_rect = matches!(
        &draw.body,
        DrawBody::Shape(shape) if matches!(shape.kind, ShapeKind::Rect { .. })
    );
    is_rect
        && draw.clip_bracket.is_none()
        && matches!(
            draw.paint.stroke,
            Some(eikogram::Stroke::NoneWithZeroWidth) | None
        )
        && matches!(
            draw.paint.fill.as_ref().map(|f| &f.style),
            Some(eikogram::FillStyle::Solid { .. })
        )
}

fn xform_of(matrix: &eikogram::Matrix) -> crate::XForm {
    crate::XForm {
        m11: crate::Float32::from_f32(matrix.m11 as f32),
        m12: crate::Float32::from_f32(matrix.m12 as f32),
        m21: crate::Float32::from_f32(matrix.m21 as f32),
        m22: crate::Float32::from_f32(matrix.m22 as f32),
        dx: crate::Float32::from_f32(matrix.dx as f32),
        dy: crate::Float32::from_f32(matrix.dy as f32),
    }
}

fn color_of(color: eikogram::Color) -> crate::ColorRef {
    crate::ColorRef {
        red: color.red,
        green: color.green,
        blue: color.blue,
        reserved: 255,
    }
}

fn point_of(point: DevicePoint) -> crate::Point {
    crate::Point {
        x: point.x as i32,
        y: point.y as i32,
    }
}

fn rect_of(rect: DeviceRect) -> crate::Rect {
    crate::Rect {
        left: rect.left as i32,
        top: rect.top as i32,
        right: rect.right as i32,
        bottom: rect.bottom as i32,
    }
}

fn source_default() -> crate::BitmapSource {
    crate::BitmapSource {
        position: crate::Point { x: 0, y: 0 },
        transform: crate::XForm {
            m11: crate::Float32::from_f32(0.0),
            m12: crate::Float32::from_f32(0.0),
            m21: crate::Float32::from_f32(0.0),
            m22: crate::Float32::from_f32(0.0),
            dx: crate::Float32::from_f32(0.0),
            dy: crate::Float32::from_f32(0.0),
        },
        background_color: crate::ColorRef {
            red: 0,
            green: 0,
            blue: 0,
            reserved: 0,
        },
        usage: 0,
    }
}

/// Parses the carried font identity bytes back into the model's logical
/// font (the 92-byte LOGFONT payload: five words of metrics, eight flag
/// bytes, then the 64-byte UTF-16 face field).
fn font_of(bytes: &[u8]) -> crate::Font {
    let word_at = |at: usize| -> i32 {
        if at + 4 > bytes.len() {
            return 0;
        }
        i32::from_le_bytes(bytes[at..at + 4].try_into().expect("sliced above"))
    };
    let mut face_name = [0u16; 32];
    for (index, unit) in face_name.iter_mut().enumerate() {
        let at = 28 + index * 2;
        if at + 2 <= bytes.len() {
            *unit = u16::from_le_bytes(bytes[at..at + 2].try_into().expect("sliced above"));
        }
    }
    crate::Font::LogFont(crate::LogFont {
        height: word_at(0),
        width: word_at(4),
        escapement: word_at(8),
        orientation: word_at(12),
        weight: word_at(16),
        italic: bytes.get(20).copied().unwrap_or(0),
        underline: bytes.get(21).copied().unwrap_or(0),
        strike_out: bytes.get(22).copied().unwrap_or(0),
        char_set: bytes.get(23).copied().unwrap_or(0),
        out_precision: bytes.get(24).copied().unwrap_or(0),
        clip_precision: bytes.get(25).copied().unwrap_or(0),
        quality: bytes.get(26).copied().unwrap_or(0),
        pitch_and_family: bytes.get(27).copied().unwrap_or(0),
        face_name,
    })
}

/// Splits a flat geometry into its MoveTo-delimited contours.
fn contours(geometry: &eikogram::PathGeometry) -> Vec<eikogram::PathGeometry> {
    let mut out: Vec<eikogram::PathGeometry> = Vec::new();
    for segment in &geometry.segments {
        if matches!(segment, eikogram::Segment::MoveTo { .. }) || out.is_empty() {
            out.push(eikogram::PathGeometry::new(geometry.join));
        }
        out.last_mut()
            .expect("pushed above")
            .segments
            .push(*segment);
    }
    out
}

fn flat_points(contour: &eikogram::PathGeometry) -> Vec<crate::Point> {
    let mut out = Vec::new();
    for segment in &contour.segments {
        match segment {
            eikogram::Segment::MoveTo { x, y } | eikogram::Segment::LineTo { x, y } => {
                out.push(crate::Point {
                    x: *x as i32,
                    y: *y as i32,
                });
            }
            eikogram::Segment::CubicTo {
                x1,
                y1,
                x2,
                y2,
                x,
                y,
            } => {
                for (px, py) in [(x1, y1), (x2, y2), (x, y)] {
                    out.push(crate::Point {
                        x: *px as i32,
                        y: *py as i32,
                    });
                }
            }
            eikogram::Segment::ArcTo { x, y, .. } => out.push(crate::Point {
                x: *x as i32,
                y: *y as i32,
            }),
            eikogram::Segment::Close => {}
        }
    }
    out
}

fn bounds_of(points: &[crate::Point]) -> crate::Rect {
    if points.is_empty() {
        return crate::Rect {
            left: 0,
            top: 0,
            right: 0,
            bottom: 0,
        };
    }
    let (mut left, mut top, mut right, mut bottom) =
        (points[0].x, points[0].y, points[0].x, points[0].y);
    for point in points {
        left = left.min(point.x);
        right = right.max(point.x);
        top = top.min(point.y);
        bottom = bottom.max(point.y);
    }
    crate::Rect {
        left,
        top,
        right,
        bottom,
    }
}
