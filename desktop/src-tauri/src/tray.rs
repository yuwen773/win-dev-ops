use std::{fs, path::Path, sync::Mutex, time::Duration};

use serde::{Deserialize, Serialize};
use tauri::{
    image::Image,
    menu::{Menu, MenuItem, PredefinedMenuItem, Submenu},
    tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent},
    App, AppHandle, Emitter, Manager, PhysicalPosition, PhysicalSize, RunEvent, State,
    WebviewWindow, WebviewWindowBuilder, Window, WindowEvent,
};

use crate::{local_data, AppState};

const ID: &str = "desktop-tray";

#[derive(Serialize)]
pub struct QuickAction {
    kind: &'static str,
    value: String,
}

#[derive(Default)]
struct PendingQuickAction(Mutex<Option<QuickAction>>);

fn queue_quick_action(app: &AppHandle, kind: &'static str, value: &str) {
    let pending = app.state::<PendingQuickAction>();
    if let Ok(mut action) = pending.0.lock() {
        *action = Some(QuickAction { kind, value: value.into() });
    }
    if let Err(error) = open_window(app) {
        eprintln!("could not open the desktop window: {error}");
        return;
    }
    let _ = app.emit("tray-quick-action", ());
}

#[tauri::command]
pub fn take_tray_quick_action(app: AppHandle) -> Result<Option<QuickAction>, String> {
    app.state::<PendingQuickAction>().0.lock().map(|mut action| action.take()).map_err(|error| error.to_string())
}

#[derive(Clone, Deserialize, Serialize)]
#[serde(default)]
pub struct DesktopPrefs {
    close_to_tray: bool,
    language: String,
    geometry: Option<Geometry>,
}

#[derive(Clone, Deserialize, Serialize)]
struct Geometry {
    x: i32,
    y: i32,
    width: u32,
    height: u32,
}

impl Default for DesktopPrefs {
    fn default() -> Self {
        Self { close_to_tray: true, language: "en-US".into(), geometry: None }
    }
}

impl DesktopPrefs {
    pub fn load(directory: &Path) -> Mutex<Self> {
        Mutex::new(fs::read(directory.join("window-settings.json")).ok()
            .and_then(|data| serde_json::from_slice(&data).ok()).unwrap_or_default())
    }

    fn save(&self, directory: &Path) -> Result<(), String> {
        fs::create_dir_all(directory).map_err(|error| error.to_string())?;
        let temp = directory.join(format!("window-settings-{}.tmp", engine_core::ops_runner::unique_token()));
        fs::write(&temp, serde_json::to_vec(self).map_err(|error| error.to_string())?).map_err(|error| error.to_string())?;
        if let Err(error) = fs::rename(&temp, directory.join("window-settings.json")) {
            let _ = fs::remove_file(temp);
            return Err(error.to_string());
        }
        Ok(())
    }
}

fn labels(language: &str) -> (&'static str, &'static str, &'static str) {
    if language == "zh-CN" { ("打开", "退出", "待审批计划") } else { ("Open", "Exit", "Plans awaiting approval") }
}

fn list_network_profiles() -> Vec<String> {
    let dir = local_data().join("windows-network-ops").join("profiles");
    let Ok(entries) = fs::read_dir(dir) else { return Vec::new(); };
    let mut names: Vec<String> = entries
        .flatten()
        .filter_map(|entry| {
            let path = entry.path();
            if path.extension().and_then(|e| e.to_str()).is_some_and(|e| e.eq_ignore_ascii_case("json")) {
                path.file_stem().and_then(|s| s.to_str()).map(ToOwned::to_owned)
            } else {
                None
            }
        })
        .collect();
    names.sort();
    names.truncate(8);
    names
}

fn make_menu(app: &AppHandle, language: &str) -> tauri::Result<Menu<tauri::Wry>> {
    let (open, exit, _) = labels(language);
    let zh = language == "zh-CN";
    let power_menu = Submenu::with_items(
        app,
        if zh { "电源模式 (需预览确认)" } else { "Power Overlay (Preview)" },
        true,
        &[
            &MenuItem::with_id(app, "power:Balanced", if zh { "平衡 (Balanced)" } else { "Balanced" }, true, None::<&str>)?,
            &MenuItem::with_id(app, "power:BetterPerformance", if zh { "更好性能 (Better)" } else { "Better Performance" }, true, None::<&str>)?,
            &MenuItem::with_id(app, "power:BestPerformance", if zh { "最佳性能 (Best)" } else { "Best Performance" }, true, None::<&str>)?,
        ],
    )?;
    let profiles = list_network_profiles();
    let mut net_items: Vec<MenuItem<tauri::Wry>> = Vec::new();
    for name in &profiles {
        net_items.push(MenuItem::with_id(app, format!("net:{name}"), name, true, None::<&str>)?);
    }
    let net_refs: Vec<&dyn tauri::menu::IsMenuItem<tauri::Wry>> =
        net_items.iter().map(|item| item as &dyn tauri::menu::IsMenuItem<tauri::Wry>).collect();
    let net_menu = if net_refs.is_empty() {
        let empty = MenuItem::with_id(app, "net:none", if zh { "无已保存场景" } else { "No saved profiles" }, false, None::<&str>)?;
        Submenu::with_items(app, if zh { "网络场景 (需预览确认)" } else { "Network Profile (Preview)" }, true, &[&empty])?
    } else {
        Submenu::with_items(app, if zh { "网络场景 (需预览确认)" } else { "Network Profile (Preview)" }, true, &net_refs)?
    };
    Menu::with_items(app, &[
        &MenuItem::with_id(app, "open", open, true, None::<&str>)?,
        &PredefinedMenuItem::separator(app)?,
        &power_menu,
        &net_menu,
        &PredefinedMenuItem::separator(app)?,
        &MenuItem::with_id(app, "exit", exit, true, None::<&str>)?,
    ])
}

pub fn setup(app: &mut App) -> Result<(), Box<dyn std::error::Error>> {
    app.manage(PendingQuickAction::default());
    let handle = app.handle();
    let state = handle.state::<AppState>();
    let language = state.prefs.lock().map(|prefs| prefs.language.clone()).unwrap_or_default();
    let mut builder = TrayIconBuilder::with_id(ID)
        .menu(&make_menu(handle, &language)?)
        .tooltip("Win Dev Ops Desktop")
        .show_menu_on_left_click(false)
        .on_menu_event(|app, event| {
            let id = event.id.as_ref();
            if id == "open" {
                if let Err(error) = open_window(app) { eprintln!("could not open the desktop window: {error}"); }
            } else if id == "exit" {
                app.exit(0);
            } else if let Some(overlay) = id.strip_prefix("power:") {
                queue_quick_action(app, "power_overlay", overlay);
            } else if let Some(profile) = id.strip_prefix("net:") {
                if profile != "none" {
                    queue_quick_action(app, "network_profile", profile);
                }
            }
        })
        .on_tray_icon_event(|icon, event| {
            if matches!(event, TrayIconEvent::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, .. }) {
                if let Err(error) = open_window(icon.app_handle()) { eprintln!("could not open the desktop window: {error}"); }
            }
        });
    if let Some(icon) = app.default_window_icon() { builder = builder.icon(icon.clone()); }
    builder.build(handle)?;
    if let Some(window) = app.get_webview_window("main") { restore_geometry(handle, &window); }
    let handle = handle.clone();
    tauri::async_runtime::spawn(async move { watch_inbox(handle).await; });
    Ok(())
}

pub fn window_event(window: &Window, event: &WindowEvent) {
    if let WindowEvent::CloseRequested { api, .. } = event {
        if window.label() != "main" { return; }
        let app = window.app_handle();
        let state = app.state::<AppState>();
        let stay_open = match state.prefs.lock() {
            Ok(mut prefs) => {
                if let (Ok(position), Ok(size)) = (window.outer_position(), window.inner_size()) {
                    prefs.geometry = Some(Geometry { x: position.x, y: position.y, width: size.width, height: size.height });
                }
                let _ = prefs.save(&state.work_dir);
                prefs.close_to_tray
            }
            Err(_) => false,
        };
        if stay_open {
            api.prevent_close();
            if let Err(error) = window.destroy() { eprintln!("could not dispose of the desktop window: {error}"); }
        } else {
            app.exit(0);
        }
    }
}

pub fn run_event(_app: &AppHandle, event: RunEvent) {
    if let RunEvent::ExitRequested { code: None, api, .. } = event { api.prevent_exit(); }
}

fn open_window(app: &AppHandle) -> tauri::Result<()> {
    if let Some(window) = app.get_webview_window("main") {
        window.unminimize()?;
        window.show()?;
        return window.set_focus();
    }
    let Some(config) = app.config().app.windows.iter().find(|window| window.label == "main") else {
        eprintln!("main window configuration is missing");
        return Ok(());
    };
    let window = WebviewWindowBuilder::from_config(app, config)?.build()?;
    restore_geometry(app, &window);
    window.set_focus()
}

fn restore_geometry(app: &AppHandle, window: &WebviewWindow) {
    let state = app.state::<AppState>();
    let Ok(prefs) = state.prefs.lock() else { return };
    let Some(geometry) = prefs.geometry.as_ref() else { return };
    let width = geometry.width.clamp(900, 7680).max(200);
    let height = geometry.height.clamp(600, 4320).max(100);
    let _ = window.set_size(PhysicalSize::new(width, height));
    if window.available_monitors().is_ok_and(|monitors| monitors.iter().any(|monitor| {
        let position = monitor.position();
        let size = monitor.size();
        geometry.x >= position.x && geometry.x + 80 < position.x + size.width as i32
            && geometry.y >= position.y && geometry.y + 32 < position.y + size.height as i32
    })) {
        let _ = window.set_position(PhysicalPosition::new(geometry.x, geometry.y));
    }
}

async fn watch_inbox(app: AppHandle) {
    let mut previous = Vec::new();
    loop {
        let handle = app.clone();
        let result = tauri::async_runtime::spawn_blocking(move || handle.state::<AppState>().inbox.list()).await;
        if let Ok(Ok(plans)) = result {
            let ids = plans.into_iter().filter(|plan| !plan.approval_started).map(|plan| plan.request_id).collect::<Vec<_>>();
            if ids != previous {
                let state = app.state::<AppState>();
                let language = state.prefs.lock().map(|prefs| prefs.language.clone()).unwrap_or_default();
                let (_, _, text) = labels(&language);
                let count = ids.len();
                if let Some(tray) = app.tray_by_id(ID) {
                    let _ = tray.set_tooltip(Some(format!("Win Dev Ops Desktop · {text}: {count}")));
                    let _ = tray.set_icon(app.default_window_icon().map(|icon| badge_icon(icon, count > 0)));
                }
                if ids.iter().any(|id| !previous.contains(id)) {
                    if let Err(error) = show_toast(&app, &format!("{text}: {count}")) {
                        eprintln!("could not show the inbox notification: {error}");
                    }
                }
                let _ = app.emit("inbox-changed", count);
                previous = ids;
            }
        }
        tokio::time::sleep(Duration::from_secs(30)).await;
    }
}

fn badge_icon(icon: &Image<'_>, pending: bool) -> Image<'static> {
    let (width, height) = (icon.width(), icon.height());
    let mut rgba = icon.rgba().to_vec();
    if pending {
        let radius = (width.min(height) / 6).max(2) as i32;
        let (cx, cy) = (width as i32 - radius - 1, radius + 1);
        for y in 0..height as i32 {
            for x in 0..width as i32 {
                if (x - cx).pow(2) + (y - cy).pow(2) <= radius.pow(2) {
                    let offset = ((y as u32 * width + x as u32) * 4) as usize;
                    rgba[offset..offset + 4].copy_from_slice(&[240, 164, 48, 255]);
                }
            }
        }
    }
    Image::new_owned(rgba, width, height)
}

#[cfg(windows)]
fn show_toast(app: &AppHandle, text: &str) -> windows::core::Result<()> {
    use windows::{core::HSTRING, Data::Xml::Dom::XmlDocument, UI::Notifications::{ToastNotification, ToastNotificationManager}, Win32::System::WinRT::{RoInitialize, RoUninitialize, RO_INIT_MULTITHREADED}};
    unsafe { RoInitialize(RO_INIT_MULTITHREADED)?; }
    let result = (|| {
        let xml = XmlDocument::new()?;
        xml.LoadXml(&HSTRING::from(format!("<toast><visual><binding template=\"ToastGeneric\"><text>Win Dev Ops Desktop</text><text>{text}</text></binding></visual></toast>")))?;
        let notification = ToastNotification::CreateToastNotification(&xml)?;
        ToastNotificationManager::CreateToastNotifierWithId(&HSTRING::from(&app.config().identifier))?.Show(&notification)
    })();
    unsafe { RoUninitialize(); }
    result
}

#[cfg(not(windows))]
fn show_toast(_app: &AppHandle, _text: &str) -> tauri::Result<()> { Ok(()) }

#[tauri::command]
pub fn close_to_tray(state: State<'_, AppState>) -> Result<bool, String> {
    Ok(state.prefs.lock().map_err(|error| error.to_string())?.close_to_tray)
}

#[tauri::command(async)]
pub fn update_window_settings(app: AppHandle, state: State<'_, AppState>, language: String, close_to_tray: bool) -> Result<(), String> {
    if !matches!(language.as_str(), "zh-CN" | "en-US") { return Err("invalid desktop language".into()); }
    let mut prefs = state.prefs.lock().map_err(|error| error.to_string())?;
    if prefs.language == language && prefs.close_to_tray == close_to_tray { return Ok(()); }
    let mut updated = prefs.clone();
    updated.language = language;
    updated.close_to_tray = close_to_tray;
    updated.save(&state.work_dir)?;
    *prefs = updated;
    let menu_language = prefs.language.clone();
    drop(prefs);
    if let Some(tray) = app.tray_by_id(ID) {
        tray.set_menu(Some(make_menu(&app, &menu_language).map_err(|error| error.to_string())?))
            .map_err(|error| error.to_string())?;
    }
    Ok(())
}
