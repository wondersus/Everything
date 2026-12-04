//! Alternates independent terms, then extends each as a person typing would.
mod common;
use common::reply;
use serde_json::json;
use std::ffi::CString;
use everything_native::*;
fn main() {
    let path = CString::new(std::env::args().nth(1).expect("snapshot")).unwrap();
    let mut engine = std::ptr::null_mut();
    unsafe {
        let loaded = reply(cn_engine_open(path.as_ptr(), &mut engine));
        assert_eq!(loaded["status"], "ok", "{loaded}");
        let mut measurements = vec![];
        let mut total = 0;
        let mut gen_id = 0;
        for round in 0..35 {
            for q in [
                "entry-003",
                "rep",
                "repo",
                "repor",
                "report",
                "report-",
                "report-0",
                "report-00",
            ] {
                gen_id += 1;
                let q_c = CString::new(q).unwrap();
                let request = cn_request_new();
                let r = reply(cn_search(
                    engine,
                    request,
                    gen_id,
                    q_c.as_ptr(),
                    c"".as_ptr(),
                    false,
                ));
                cn_request_free(request);
                assert_eq!(r["status"], "ok", "{r}");
                if round >= 5 && q != "entry-003" && q != "rep" {
                    measurements.push(r["search_and_sort_ms"].as_f64().unwrap());
                    total += r["total"].as_u64().unwrap();
                }
            }
        }
        measurements.sort_by(f64::total_cmp);
        println!(
            "{}",
            json!({"entries":loaded["total"],"samples":measurements.len(),"sum_matches":total,
            "p50_ms":measurements[(measurements.len()-1)/2],"p95_ms":measurements[(measurements.len()*95).div_ceil(100)-1]})
        );
        cn_engine_close(engine);
    }
}
