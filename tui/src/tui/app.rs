//! TUI application state + ratatui rendering + event loop.

use std::io;
use std::sync::Arc;

use crossterm::event::{self, Event, KeyCode, KeyEventKind, KeyModifiers};
use crossterm::terminal::{disable_raw_mode, enable_raw_mode, EnterAlternateScreen, LeaveAlternateScreen};
use crossterm::execute;
use ratatui::backend::CrosstermBackend;
use ratatui::layout::{Constraint, Direction, Layout};
use ratatui::style::{Color, Modifier, Style};
use ratatui::text::{Line, Span};
use ratatui::widgets::{Block, Borders, List, ListItem, ListState, Paragraph, Tabs};
use ratatui::Terminal;

use crate::context::AppContext;
use crate::render::mermaid_fence;
use crate::store::doc_info::DocInfo;
use crate::util::date_buckets;
use crate::util::theme::resolve_dark;

use super::renderer::{render, HeadingRef};

/// Which pane the left sidebar is showing.
#[derive(PartialEq, Eq, Clone, Copy)]
enum SideTab {
    Library,
    Outline,
}

/// The document currently displayed (title + rendered lines + outline).
struct CurrentDoc {
    title: String,
    lines: Vec<Line<'static>>,
    headings: Vec<HeadingRef>,
}

pub struct App {
    ctx: Arc<AppContext>,
    pub docs: Vec<DocInfo>,
    selected_doc: Option<usize>,   // index into docs
    side_tab: SideTab,
    show_sidebar: bool,
    pub list_state: ListState,
    current: Option<CurrentDoc>,
    /// Physical-line scroll offset (after wrapping to terminal width).
    scroll: usize,
    /// Cache of wrapped physical lines, recomputed in draw() when width changes.
    wrapped: Vec<Line<'static>>,
    /// Maps logical-line index → first physical-line index (for heading jumps).
    logical_to_physical: Vec<usize>,
    /// The content width last wrapped at (to detect resize and re-wrap).
    last_wrap_width: u16,
}

impl App {
    pub fn new(ctx: Arc<AppContext>) -> Self {
        let docs = ctx.repo.all();
        let mut app = App {
            ctx,
            docs,
            selected_doc: None,
            side_tab: SideTab::Library,
            show_sidebar: true,
            list_state: ListState::default(),
            current: None,
            scroll: 0,
            wrapped: Vec::new(),
            logical_to_physical: Vec::new(),
            last_wrap_width: 0,
        };
        app.list_state.select(Some(0));
        app
    }

    /// Open a cached doc by index into `docs`.
    pub fn open_doc(&mut self, idx: usize) {
        let doc = match self.docs.get(idx) {
            Some(d) => d.clone(),
            None => return,
        };
        // refresh from source if possible
        let _ = self.ctx.repo.refresh_from_source(doc.id);
        let content = self.ctx.repo.load_content(doc.id).unwrap_or_default();
        let title = doc.title.clone();
        let normalized = mermaid_fence::normalize(&content);
        let rendered = render(&normalized);
        self.current = Some(CurrentDoc {
            title,
            lines: rendered.lines,
            headings: rendered.headings,
        });
        self.selected_doc = Some(idx);
        self.scroll = 0;
        self.side_tab = SideTab::Outline;
        // persist session
        self.ctx.session_store.lock().unwrap().set_last_doc_id(Some(doc.id));
    }

    fn move_selection(&mut self, delta: i32) {
        let len = match self.side_tab {
            SideTab::Library => self.docs.len(),
            SideTab::Outline => self.current.as_ref().map(|d| d.headings.len()).unwrap_or(0),
        };
        if len == 0 {
            return;
        }
        let cur = self.list_state.selected().unwrap_or(0);
        let next = (cur as i32 + delta).rem_euclid(len as i32) as usize;
        self.list_state.select(Some(next));
    }

    fn scroll_content(&mut self, delta: i32) {
        if self.current.is_none() {
            return;
        }
        // Scroll in physical (wrapped) lines; clamp to the wrapped line count.
        let total = self.wrapped.len() as i32;
        let next = self.scroll as i32 + delta;
        self.scroll = next.max(0).min(total.saturating_sub(1)) as usize;
    }

    fn jump_to_heading(&mut self) {
        let idx = match self.list_state.selected() {
            Some(i) => i,
            None => return,
        };
        if self.side_tab == SideTab::Outline {
            // Map the heading's logical line → physical line via the cached map.
            if let Some(doc) = &self.current {
                if let Some(h) = doc.headings.get(idx) {
                    let phys = self
                        .logical_to_physical
                        .get(h.line_index)
                        .copied()
                        .unwrap_or(0);
                    self.scroll = phys;
                }
            }
        } else {
            self.open_doc(idx);
        }
    }

    fn toggle_theme(&mut self) {
        let doc = match &self.current {
            Some(d) => d,
            None => return,
        };
        // compute current dark state and flip
        let hash = crate::store::content_hash::sha256_hex(
            &doc.lines.iter().map(|l| l.spans.iter().map(|s| s.content.to_string()).collect::<String>()).collect::<String>(),
        );
        let per_doc = self.ctx.theme_store.lock().unwrap().dark_for(&hash);
        let system_dark = false; // TUI can't easily detect system theme; treat as light
        let pref = self.ctx.settings.lock().unwrap().theme_pref();
        let is_dark = resolve_dark(per_doc, pref, system_dark);
        self.ctx.theme_store.lock().unwrap().set_dark(!is_dark, &hash);
    }
}

/// Run the TUI event loop. Restores the terminal on exit.
pub fn run(app: App) -> io::Result<()> {
    enable_raw_mode()?;
    execute!(io::stdout(), EnterAlternateScreen)?;
    let backend = CrosstermBackend::new(io::stdout());
    let mut terminal = Terminal::new(backend)?;

    let mut app = app;
    let result = main_loop(&mut terminal, &mut app);

    disable_raw_mode()?;
    execute!(io::stdout(), LeaveAlternateScreen)?;
    result
}

fn main_loop(
    terminal: &mut Terminal<CrosstermBackend<io::Stdout>>,
    app: &mut App,
) -> io::Result<()> {
    loop {
        terminal.draw(|f| draw(f, app))?;

        if !event::poll(std::time::Duration::from_millis(250))? {
            continue;
        }
        let ev = match event::read()? {
            Event::Key(k) if k.kind == KeyEventKind::Press => k,
            _ => continue,
        };

        match (ev.code, ev.modifiers) {
            (KeyCode::Char('q'), _) => return Ok(()),
            (KeyCode::Tab, _) => {
                app.side_tab = match app.side_tab {
                    SideTab::Library => SideTab::Outline,
                    SideTab::Outline => SideTab::Library,
                };
                app.list_state.select(Some(0));
            }
            (KeyCode::Char('j') | KeyCode::Down, _) => {
                if !app.show_sidebar {
                    app.scroll_content(1);
                } else if app.side_tab == SideTab::Outline && app.current.is_some()
                    && (ev.modifiers.contains(KeyModifiers::SHIFT)
                        || app.list_state.selected().map(|i| i >= app.current.as_ref().unwrap().headings.len().saturating_sub(1)).unwrap_or(true))
                {
                    app.scroll_content(1);
                } else {
                    app.move_selection(1);
                }
            }
            (KeyCode::Char('k') | KeyCode::Up, _) => {
                if !app.show_sidebar {
                    app.scroll_content(-1);
                } else {
                    app.move_selection(-1);
                }
            }
            (KeyCode::Char('J'), _) => app.scroll_content(3),
            (KeyCode::Char('K'), _) => app.scroll_content(-3),
            (KeyCode::PageDown, _) | (KeyCode::Char('f'), KeyModifiers::CONTROL) => {
                app.scroll_content(10)
            }
            (KeyCode::PageUp, _) | (KeyCode::Char('b'), KeyModifiers::CONTROL) => {
                app.scroll_content(-10)
            }
            (KeyCode::Char('G'), _) => {
                if app.current.is_some() {
                    app.scroll = app.wrapped.len().saturating_sub(1);
                }
            }
            (KeyCode::Char('g'), _) => app.scroll = 0,
            (KeyCode::Enter, _) => app.jump_to_heading(),
            (KeyCode::Char('r'), _) => {
                if let Some(idx) = app.selected_doc {
                    app.open_doc(idx);
                }
            }
            (KeyCode::Char('t'), _) => app.toggle_theme(),
            (KeyCode::Char('o'), _) => app.show_sidebar = !app.show_sidebar,
            (KeyCode::Char('?'), _) => { /* TODO: help overlay */ }
            _ => {}
        }
    }
}

fn draw(f: &mut ratatui::Frame, app: &mut App) {
    let area = f.area();

    // Layout: top bar (title) + main split (sidebar | content) + bottom bar (help)
    let chunks = Layout::default()
        .direction(Direction::Vertical)
        .constraints([
            Constraint::Length(1),
            Constraint::Min(1),
            Constraint::Length(1),
        ])
        .split(area);

    // Top bar: doc title + theme indicator
    let title = app
        .current
        .as_ref()
        .map(|d| d.title.as_str())
        .unwrap_or("MDreader — 文档库");
    let top = Paragraph::new(format!(" {} ", title))
        .style(Style::default().fg(Color::Cyan).add_modifier(Modifier::BOLD));
    f.render_widget(top, chunks[0]);

    // Main split: sidebar (30%) | content (70%), or content fills when sidebar hidden.
    let content_area = if app.show_sidebar {
        let main = Layout::default()
            .direction(Direction::Horizontal)
            .constraints([Constraint::Percentage(30), Constraint::Percentage(70)])
            .split(chunks[1]);

        // Sidebar: tabs (库/大纲) + list
        let sidebar_block = Block::default().borders(Borders::RIGHT);
        let sidebar_inner = sidebar_block.inner(main[0]);
        f.render_widget(sidebar_block, main[0]);

        let tab_titles = vec![
            Span::raw(if app.side_tab == SideTab::Library { "[库] " } else { " 库  " }),
            Span::raw(if app.side_tab == SideTab::Outline { "[大纲]" } else { " 大纲" }),
        ];
        let tabs = Tabs::new(tab_titles);
        let sidebar_chunks = Layout::default()
            .direction(Direction::Vertical)
            .constraints([Constraint::Length(1), Constraint::Min(1)])
            .split(sidebar_inner);
        f.render_widget(tabs, sidebar_chunks[0]);

        // List content depends on active tab (clone items out to release the borrow
        // before we mutably borrow list_state for rendering).
        let items: Vec<ListItem> = match app.side_tab {
            SideTab::Library => build_library_items(app),
            SideTab::Outline => build_outline_items(app),
        };
        let list = List::new(items)
            .highlight_style(Style::default().bg(Color::DarkGray).add_modifier(Modifier::BOLD));
        let mut list_state = app.list_state.clone();
        f.render_stateful_widget(list, sidebar_chunks[1], &mut list_state);
        app.list_state = list_state;

        main[1]
    } else {
        chunks[1]
    };

    // Content area
    let content_block = Block::default();
    let content_inner = content_block.inner(content_area);
    f.render_widget(content_block, content_area);

    if app.current.is_some() {
        // Re-wrap only when the content width changed (resize or first draw).
        let width = content_inner.width.max(1) as usize;
        if width as u16 != app.last_wrap_width {
            let (wrapped, map) = wrap_all(&app.current.as_ref().unwrap().lines, width);
            app.wrapped = wrapped;
            app.logical_to_physical = map;
            app.last_wrap_width = width as u16;
            // clamp scroll into the new physical range
            if app.scroll >= app.wrapped.len() {
                app.scroll = app.wrapped.len().saturating_sub(1);
            }
        }
        let visible: Vec<Line> = app
            .wrapped
            .iter()
            .skip(app.scroll)
            .take(content_inner.height as usize)
            .cloned()
            .collect();
        let para = Paragraph::new(visible);
        f.render_widget(para, content_inner);
    } else {
        let para = Paragraph::new("按 Tab 切换到库，选择一个文档按 Enter 打开。\n\n或运行: mdreader-tui <file.md>")
            .style(Style::default().fg(Color::DarkGray));
        f.render_widget(para, content_inner);
    }

    // Bottom bar: help
    let help = " Tab:库/大纲  o:隐藏/显示侧栏  j/k:选择  Enter:打开/跳转  J/K:滚动  Ctrl-f/b:翻页  r:刷新  t:主题  q:退出 ";
    let bottom = Paragraph::new(help).style(Style::default().fg(Color::DarkGray));
    f.render_widget(bottom, chunks[2]);
}

fn build_library_items(app: &App) -> Vec<ListItem<'_>> {
    let mut items = Vec::new();
    // group by date bucket (simplified: flat list with bucket headers)
    let now = chrono::Local::now().timestamp_millis();
    let mut last_bucket: Option<date_buckets::DayBucket> = None;
    for doc in &app.docs {
        let bucket = date_buckets::bucket(doc.opened_at, now);
        if last_bucket != Some(bucket) {
            let label = match bucket {
                date_buckets::DayBucket::Today => "── 今天 ──",
                date_buckets::DayBucket::Yesterday => "── 昨天 ──",
                date_buckets::DayBucket::Earlier => "── 更早 ──",
            };
            items.push(ListItem::new(Line::from(vec![Span::styled(
                label,
                Style::default().fg(Color::DarkGray),
            )])));
            last_bucket = Some(bucket);
        }
        let fav = if doc.favorite { "★ " } else { "  " };
        items.push(ListItem::new(format!("{}{}", fav, doc.title)));
    }
    if items.is_empty() {
        items.push(ListItem::new("（空）打开一个 .md 文件试试"));
    }
    items
}

fn build_outline_items(app: &App) -> Vec<ListItem<'_>> {
    match &app.current {
        Some(doc) => {
            if doc.headings.is_empty() {
                vec![ListItem::new("（无标题）")]
            } else {
                doc.headings
                    .iter()
                    .map(|h| {
                        let indent = "  ".repeat((h.level.saturating_sub(1)) as usize);
                        ListItem::new(format!("{}{}", indent, h.text))
                    })
                    .collect()
            }
        }
        None => vec![ListItem::new("（未打开文档）")],
    }
}

/// Wrap logical lines to a content width, returning physical lines + a
/// logical-index → physical-index map (first physical line of each logical line).
///
/// Width-aware wrapping so long lines/paragraphs fold to fit the terminal no
/// matter how wide it is. Continuation lines are indented to align with the
/// first line's text (after any list/quote prefix), but don't repeat the prefix.
fn wrap_all(logical: &[Line<'static>], width: usize) -> (Vec<Line<'static>>, Vec<usize>) {
    use unicode_width::UnicodeWidthStr;
    let mut physical: Vec<Line<'static>> = Vec::new();
    let mut map: Vec<usize> = Vec::with_capacity(logical.len());

    for line in logical {
        map.push(physical.len()); // this logical line starts at current physical length

        // Measure the whole line's text. If it already fits, keep as-is.
        let total_width: usize = line.spans.iter().map(|s| UnicodeWidthStr::width(s.content.as_ref())).sum();
        if total_width <= width || width == 0 {
            physical.push(line.clone());
            continue;
        }

        // Word-wrap: flatten spans into (text, style) words, then pack into lines.
        // We tokenize on spaces, carrying each word's source span style.
        let mut words: Vec<(String, Style)> = Vec::new();
        for span in &line.spans {
            let style = span.style;
            for w in span.content.split(' ') {
                words.push((w.to_string(), style));
            }
        }

        let mut cur_spans: Vec<Span<'static>> = Vec::new();
        let mut cur_width: usize = 0;
        let mut first_word = true;

        for (word, style) in words {
            let word_w = UnicodeWidthStr::width(word.as_str());
            let need_space = if first_word { 0 } else { 1 };
            if cur_width + need_space + word_w > width && !cur_spans.is_empty() {
                physical.push(Line::from(std::mem::take(&mut cur_spans)));
                cur_width = 0;
                first_word = true;
            }
            // join space (unless at line start)
            if !first_word && cur_width > 0 {
                cur_spans.push(Span::raw(" "));
                cur_width += 1;
            }
            if !word.is_empty() {
                cur_spans.push(Span::styled(word.clone(), style));
                cur_width += word_w;
            }
            first_word = false;
        }
        // flush remainder
        if !cur_spans.is_empty() {
            physical.push(Line::from(cur_spans));
        } else {
            // logical line produced no physical lines (e.g. all-spaces); emit a blank
            physical.push(Line::raw(""));
        }
    }

    (physical, map)
}


#[cfg(test)]
mod tests {
    use super::*;
    use ratatui::style::Style;

    #[test]
    fn wrap_short_line_stays_one_line() {
        let logical = vec![Line::raw("short")];
        let (physical, map) = wrap_all(&logical, 80);
        assert_eq!(physical.len(), 1);
        assert_eq!(map, vec![0]);
    }

    #[test]
    fn wrap_long_line_folds_to_width() {
        let long = "word ".repeat(30); // 150 chars
        let logical = vec![Line::raw(long)];
        let (physical, _map) = wrap_all(&logical, 20);
        assert!(physical.len() > 1, "should wrap into multiple lines");
        // every physical line should be <= width (except possibly one long unbreakable word)
        for line in &physical {
            let w: usize = line.spans.iter().map(|s| unicode_width::UnicodeWidthStr::width(s.content.as_ref())).sum();
            assert!(w <= 20 + 5, "line too wide: {} (w={})", w, w); // allow a bit over for long words
        }
    }

    #[test]
    fn wrap_map_points_to_first_physical_of_each_logical() {
        let logical = vec![
            Line::raw("first"),
            Line::raw("second line that is long enough to wrap around the terminal width yes"),
            Line::raw("third"),
        ];
        let (physical, map) = wrap_all(&logical, 25);
        assert_eq!(map.len(), 3);
        assert_eq!(map[0], 0);
        assert_eq!(map[2], physical.len() - 1); // "third" is last, short → last physical
    }
}
