use super::*;
use base64::{Engine, engine::general_purpose::STANDARD};
use serde_json::{Value, json};
use std::collections::HashMap;
use tiny_http::{Header, Method, Response, Server};

fn header(name: &str, value: &str) -> Header {
    Header::from_bytes(name, value).expect("constant HTTP header")
}
const PAGE: &str = include_str!("search.html");

fn asset(route: &str) -> Option<(std::fs::File, &'static str)> {
    let (path, mime) = match route {
        "/assets/regular.otf" => ("Fonts/Smartisan_Compact-Regular.ttf", "font/otf"),
        "/assets/medium.otf" => ("Fonts/Smartisan_Compact-Medium.ttf", "font/otf"),
        "/assets/bold.otf" => ("Fonts/Smartisan_Compact-Bold.ttf", "font/otf"),
        "/assets/icon.png" | "/assets/seal.png" => ("Brand-64.png", "image/png"),
        _ => return None,
    };
    let binary = std::env::current_exe().ok()?;
    let bin = binary.parent()?;
    if !bin.ends_with("Contents/MacOS") {
        return None;
    }
    let file = std::fs::File::open(bin.parent()?.join("Resources").join(path)).ok()?;
    Some((file, mime))
}

pub(super) fn listen(mut index: Index, bind: SocketAddr, password: Option<String>) -> Result<()> {
    let server = Server::http(bind)?;
    println!("http://{}", server.server_addr());
    let mut html = PAGE.to_owned();
    if asset("/assets/regular.otf").is_none() {
        for weight in ["regular", "medium", "bold"] {
            html = html.replace(
                &format!(", url(\"/assets/{weight}.otf\") format(\"opentype\")"),
                "",
            );
        }
    }
    let auth = password.map(|p| {
        ["everything", "wanxun"]
            .map(|user| format!("Basic {}", STANDARD.encode(format!("{user}:{p}"))))
    });
    for request in server.incoming_requests() {
        if let Some(expected) = &auth {
            if !request.headers().iter().any(|h| {
                h.field.equiv("Authorization")
                    && expected.iter().any(|value| value == h.value.as_str())
            }) {
                let _ = request.respond(
                    Response::empty(401)
                        .with_header(header("WWW-Authenticate", "Basic realm=\"Everything\"")),
                );
                continue;
            }
        }
        if request.method() != &Method::Get {
            let _ = request.respond(Response::empty(405));
            continue;
        }
        let (route, query) = request.url().split_once('?').unwrap_or((request.url(), ""));
        if let Some((file, mime)) = asset(route) {
            let _ = request.respond(
                Response::from_file(file)
                    .with_header(header("Content-Type", mime))
                    .with_header(header("Cache-Control", "private, max-age=86400")),
            );
            continue;
        }
        if route != "/" {
            let _ = request.respond(Response::empty(404));
            continue;
        }
        let params: HashMap<_, _> = form_urlencoded::parse(query.as_bytes())
            .into_owned()
            .collect();
        if let Some(filename) = params.get("download") {
            let file = index.shared_file(filename);
            match file {
                Ok(file) => {
                    let _ = request.respond(
                        Response::from_file(file)
                            .with_header(header("Content-Disposition", "attachment"))
                            .with_header(header("Content-Type", "application/octet-stream")),
                    );
                }
                Err(_) => {
                    let _ = request.respond(Response::empty(404));
                }
            }
            continue;
        }
        let (body, kind, code) = if params.get("json").is_some_and(|s| s != "0") {
            match json_page(&mut index, &params) {
                Ok(v) => (v.to_string(), "application/json; charset=utf-8", 200),
                Err(e) => (e.to_string(), "text/plain; charset=utf-8", 400),
            }
        } else {
            (html.clone(), "text/html; charset=utf-8", 200)
        };
        let _ = request.respond(
            Response::from_string(body)
                .with_status_code(code)
                .with_header(header("Content-Type", kind))
                .with_header(header("Cache-Control", "no-store"))
                .with_header(header("X-Content-Type-Options", "nosniff")),
        );
    }
    Ok(())
}
fn json_page(index: &mut Index, p: &HashMap<String, String>) -> Result<Value> {
    index.refresh()?;
    let get = |s: &str| p.get(s).map(String::as_str).unwrap_or("");
    let enabled = |s: &str| get(s) == "1";
    let modes = flags(
        enabled("path"),
        enabled("wholeword"),
        enabled("regex"),
        enabled("ignore_diacritics"),
    );
    let mut ids = search_modes(&mut index.cache, get("search"), "", enabled("case"), modes)?;
    sort(
        &mut index.cache,
        &mut ids,
        get("sort"),
        enabled("ascending") || !p.contains_key("ascending"),
    )?;
    let offset: usize = p.get("offset").map(|s| s.parse()).transpose()?.unwrap_or(0);
    let limit: usize = p
        .get("count")
        .map(|s| s.parse())
        .transpose()?
        .unwrap_or(100);
    let start = offset.min(ids.len());
    let end = start.saturating_add(limit.min(10_000)).min(ids.len());
    let results: Vec<_> = index
        .cache
        .output_rows(&ids[start..end])
        .into_iter()
        .map(|r| {
            let (parent, name) = parts(&r.filename);
            let mut v = json!({"type":if r.directory {"folder"}else{"file"},"name":name});
            if enabled("path_column") {
                v["path"] = json!(parent);
            }
            if enabled("size_column") {
                v["size"] = json!(r.size.map(|s| s.to_string()));
            }
            if enabled("date_modified_column") {
                v["date_modified"] = json!(r.modified.map(|s| s.to_string()));
            }
            if enabled("date_created_column") {
                v["date_created"] = json!(r.created.map(|s| s.to_string()));
            }
            if enabled("attributes_column") {
                v["attributes"] = json!(r.attributes);
            }
            if !r.directory && index.share_relative(&r.filename).is_some() {
                v["download"] = json!(r.filename);
            }
            v
        })
        .collect();
    Ok(json!({"totalResults":ids.len(),"results":results}))
}
