use egui::{
    CentralPanel, Color32, Context, Event, Frame, Margin, Modifiers, PointerButton, Pos2, RawInput,
    Rect, pos2, vec2,
};
use egui_extras::{Column, TableBuilder};
use egui_software_backend::{BufferMutRef, ColorFieldOrder, EguiSoftwareRender};
use sha2::{Digest, Sha256};
use std::sync::{
    Arc,
    atomic::{AtomicUsize, Ordering},
};
use std::time::{Duration, Instant};

const WIDTH: usize = 480;
const HEIGHT: usize = 420;
const ROW_HEIGHT: f32 = 24.0;

struct App {
    count: usize,
    selected: Option<usize>,
    reversed: bool,
    reveal: bool,
    row_rect: Option<Rect>,
    reverse_rect: Rect,
    reveal_rect: Rect,
    divider_x: f32,
    visible: Vec<(usize, Rect)>,
    callbacks: usize,
    built: usize,
    trace_rows: usize,
    max_rows_per_pass: usize,
    measuring: bool,
    reset: bool,
}
impl App {
    fn new(count: usize) -> Self {
        Self {
            count,
            selected: None,
            reversed: false,
            reveal: false,
            row_rect: None,
            reverse_rect: Rect::NOTHING,
            reveal_rect: Rect::NOTHING,
            divider_x: 0.0,
            visible: Vec::new(),
            callbacks: 0,
            built: 0,
            trace_rows: 0,
            max_rows_per_pass: 0,
            measuring: false,
            reset: false,
        }
    }
    fn ui(&mut self, ui: &mut egui::Ui) {
        CentralPanel::default()
            .frame(
                Frame::new()
                    .inner_margin(Margin::same(12))
                    .fill(Color32::from_rgb(247, 250, 253)),
            )
            .show(ui, |ui| {
                ui.spacing_mut().item_spacing = vec2(0.0, 0.0);
                ui.spacing_mut().interact_size.y = 24.0;
                ui.horizontal(|ui| {
                    ui.add_sized([68.0, 24.0], egui::Button::new(self.count.to_string()));
                    ui.add_sized(
                        [68.0, 24.0],
                        egui::Button::new(if self.count == 10000 {
                            "100000"
                        } else {
                            "10000"
                        }),
                    );
                    let reverse = ui.add_sized([80.0, 24.0], egui::Button::new("Reverse"));
                    self.reverse_rect = reverse.rect;
                    if reverse.clicked() {
                        self.reversed = !self.reversed;
                        self.callbacks += 1;
                    }
                    let reveal = ui.add_sized([80.0, 24.0], egui::Button::new("Reveal"));
                    self.reveal_rect = reveal.rect;
                    if reveal.clicked() {
                        self.reveal = true;
                        self.callbacks += 1;
                    }
                });
                self.visible.clear();
                self.built = 0;
                self.row_rect = None;
                let mut table = TableBuilder::new(ui)
                    .id_salt("station-table")
                    .resizable(true)
                    .column(Column::initial(153.3).at_least(50.0))
                    .column(Column::remainder().at_least(80.0))
                    .max_scroll_height(348.0)
                    .animate_scrolling(false)
                    .sense(egui::Sense::click());
                if self.reset {
                    table.reset();
                    table = table.vertical_scroll_offset(0.0);
                    self.reset = false;
                }
                if self.reveal {
                    let selected = self.selected.expect("select a station before reveal");
                    let position = if self.reversed {
                        self.count - selected
                    } else {
                        selected - 1
                    };
                    // Match the other fixtures: use the selected position as the
                    // first row, clamped so the viewport remains filled at the end.
                    let first = position.min(self.count.saturating_sub(15));
                    table = table.scroll_to_row(first, Some(egui::Align::TOP));
                    self.reveal = false;
                }
                table
                    .header(24.0, |mut header| {
                        let (_, response) = header.col(|ui| {
                            ui.label("ID");
                        });
                        self.divider_x = response.rect.right();
                        header.col(|ui| {
                            ui.label("Station");
                        });
                    })
                    .body(|body| {
                        body.rows(ROW_HEIGHT, self.count, |mut row| {
                            self.built += 1;
                            let id = if self.reversed {
                                self.count - row.index()
                            } else {
                                row.index() + 1
                            };
                            row.set_selected(self.selected == Some(id));
                            let mut clip = Rect::NOTHING;
                            let (_, first) = row.col(|ui| {
                                clip = ui.clip_rect();
                                ui.label(id.to_string());
                            });
                            row.col(|ui| {
                                ui.label(format!("Station {id}"));
                            });
                            let response = row.response();
                            if response.clicked() {
                                self.selected = Some(id);
                                self.callbacks += 1;
                            }
                            let rect = Rect::from_min_size(
                                first.rect.min,
                                vec2(response.rect.width(), ROW_HEIGHT),
                            )
                            .intersect(clip);
                            // TableBuilder may construct a buffer row outside the clip.
                            if rect.is_positive() {
                                self.visible.push((id, rect));
                                if id == 3 {
                                    self.row_rect = Some(rect);
                                }
                            }
                        });
                    });
                if self.measuring {
                    self.trace_rows += self.built;
                    self.max_rows_per_pass = self.max_rows_per_pass.max(self.built);
                }
            });
    }
}

struct Runner {
    ctx: Context,
    app: App,
    renderer: EguiSoftwareRender,
    pixels: Vec<[u8; 4]>,
    requests: Arc<AtomicUsize>,
    tick: usize,
}
impl Runner {
    fn new(count: usize) -> Self {
        let ctx = Context::default();
        ctx.set_visuals(egui::Visuals::light());
        let requests = Arc::new(AtomicUsize::new(0));
        let observed = requests.clone();
        ctx.set_request_repaint_callback(move |_| {
            observed.fetch_add(1, Ordering::Relaxed);
        });
        Self {
            ctx,
            app: App::new(count),
            renderer: EguiSoftwareRender::new(ColorFieldOrder::Rgba),
            pixels: vec![[0; 4]; WIDTH * HEIGHT],
            requests,
            tick: 0,
        }
    }
    fn frame(&mut self, events: Vec<Event>) -> (u128, u128, u128, Duration) {
        self.tick += 1;
        let raw = RawInput {
            screen_rect: Some(Rect::from_min_size(
                Pos2::ZERO,
                vec2(WIDTH as f32, HEIGHT as f32),
            )),
            time: Some(self.tick as f64 / 60.0),
            events,
            ..Default::default()
        };
        let start = Instant::now();
        let output = self.ctx.run_ui(raw, |ui| self.app.ui(ui));
        let model = start.elapsed().as_nanos();
        let start = Instant::now();
        let meshes = self.ctx.tessellate(output.shapes, output.pixels_per_point);
        let tessellation = start.elapsed().as_nanos();
        let start = Instant::now();
        let mut buffer = BufferMutRef::new(&mut self.pixels, WIDTH, HEIGHT);
        self.renderer.render(
            &mut buffer,
            &meshes,
            &output.textures_delta,
            output.pixels_per_point,
        );
        let render = start.elapsed().as_nanos();
        let delay = output.viewport_output[&egui::ViewportId::ROOT].repaint_delay;
        (model, tessellation, render, delay)
    }
}
#[derive(Default)]
struct Times {
    model: u128,
    tessellation: u128,
    render: u128,
    frames: usize,
}
impl Times {
    fn add(&mut self, t: (u128, u128, u128, Duration)) {
        self.model += t.0;
        self.tessellation += t.1;
        self.render += t.2;
        self.frames += 1;
    }
}
fn button(pos: Pos2, pressed: bool) -> Event {
    Event::PointerButton {
        pos,
        button: PointerButton::Primary,
        pressed,
        modifiers: Modifiers::NONE,
    }
}
fn click(r: &mut Runner, pos: Pos2, t: &mut Times) {
    t.add(r.frame(vec![Event::PointerMoved(pos), button(pos, true)]));
    t.add(r.frame(vec![button(pos, false)]));
}
fn save_png(path: &str, pixels: &[[u8; 4]]) {
    let file = std::fs::File::create(path).expect("create screenshot");
    let mut encoder = png::Encoder::new(file, WIDTH as u32, HEIGHT as u32);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    let mut writer = encoder.write_header().expect("PNG header");
    let data: Vec<u8> = pixels.iter().flat_map(|p| p.iter().copied()).collect();
    writer.write_image_data(&data).expect("PNG pixels");
}
fn main() {
    let args: Vec<String> = std::env::args().collect();
    assert!(
        args.len() == 3,
        "usage: vellum-egui-station ROW_COUNT OUTPUT.png"
    );
    let count: usize = args[1].parse().expect("row count");
    assert!(count == 10000 || count == 100000);
    let mut r = Runner::new(count);
    println!(
        "# egui 0.37.0; egui_extras TableBuilder; hdrshot software renderer; 480x420; 5 warmups + 30 samples"
    );
    println!(
        "records\tsample\tui_ns\ttessellation_ns\trender_ns\tfinal_ui_ns\tfinal_tessellation_ns\tfinal_render_ns\tframes\tvisible\tbuilt\ttrace_rows\tmax_rows_per_pass\tcallbacks\tdivider_px\timage_sha256"
    );
    for sample in 0..35 {
        r.app.selected = None;
        r.app.reversed = false;
        r.app.reveal = false;
        r.app.reset = true;
        r.app.callbacks = 0;
        for _ in 0..3 {
            r.frame(vec![]);
        }
        let initial_divider = r.app.divider_x;
        assert!(
            (initial_divider - 165.3).abs() < 1.0,
            "reset divider {initial_divider}"
        );
        let row = r.app.row_rect.expect("visible id 3");
        let mut t = Times::default();
        r.app.trace_rows = 0;
        r.app.max_rows_per_pass = 0;
        r.app.measuring = true;
        click(&mut r, pos2(row.left() + 15.0, row.center().y), &mut t);
        assert_eq!(
            r.app.selected,
            Some(3),
            "selection must come from actual row click"
        );
        let reverse = r.app.reverse_rect.center();
        click(&mut r, reverse, &mut t);
        assert!(r.app.reversed);
        let reveal = r.app.reveal_rect.center();
        click(&mut r, reveal, &mut t);
        // ScrollArea applies its scroll target on the next frame.
        t.add(r.frame(vec![]));
        t.add(r.frame(vec![]));
        let from = pos2(r.app.divider_x, 48.0);
        let to = pos2(from.x + 109.5, from.y);
        t.add(r.frame(vec![Event::PointerMoved(from), button(from, true)]));
        t.add(r.frame(vec![Event::PointerMoved(to)]));
        t.add(r.frame(vec![button(to, false)]));
        let final_frame = r.frame(vec![]);
        t.add(final_frame);
        r.app.measuring = false;
        assert!(r.app.max_rows_per_pass <= 17, "virtualized rows per pass");
        assert!(
            (r.app.divider_x - (initial_divider + 109.5)).abs() < 2.0,
            "divider was not dragged"
        );
        let ids: Vec<usize> = r.app.visible.iter().map(|v| v.0).collect();
        assert_eq!(
            ids,
            (1..=15).rev().collect::<Vec<_>>(),
            "actual clipped row callbacks"
        );
        assert_eq!(r.app.selected, Some(3));
        assert_eq!(
            r.app.callbacks, 3,
            "selection, reverse and reveal callbacks"
        );
        let selected_rect = r.app.row_rect.expect("selected row visible");
        let selected_pixel = r.pixels[(selected_rect.center().y as usize) * WIDTH + 200];
        let hash = format!(
            "{:x}",
            Sha256::digest(
                r.pixels
                    .iter()
                    .flat_map(|p| p.iter().copied())
                    .collect::<Vec<u8>>()
            )
        );
        if sample == 34 {
            save_png(&args[2], &r.pixels);
        }
        let actual_built = r.app.built;
        r.app.selected = None;
        r.frame(vec![]);
        let unselected_pixel = r.pixels[(selected_rect.center().y as usize) * WIDTH + 200];
        assert_ne!(
            selected_pixel, unselected_pixel,
            "rendered selection highlight"
        );
        if sample >= 5 {
            println!(
                "{count}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{:.2}\t{hash}",
                sample - 4,
                t.model,
                t.tessellation,
                t.render,
                final_frame.0,
                final_frame.1,
                final_frame.2,
                t.frames,
                ids.len(),
                actual_built,
                r.app.trace_rows,
                r.app.max_rows_per_pass,
                3,
                r.app.divider_x
            );
        }
    }
    // Drive only egui's requested repaints until settled. No OS host is attached.
    let mut settled = false;
    for _ in 0..12 {
        if r.frame(vec![]).3 == Duration::MAX {
            settled = true;
            break;
        }
    }
    assert!(settled, "egui requested continuous redraw after settling");
    let before = r.requests.load(Ordering::Relaxed);
    std::thread::sleep(Duration::from_secs(1));
    let after = r.requests.load(Ordering::Relaxed);
    assert_eq!(before, after, "repaint callback fired while idle");
    println!(
        "# idle_ms=1000 repaint_callbacks_delta={} host=offscreen",
        after - before
    );
}
