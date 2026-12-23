//! Minimal Android JNI bridge around Brave's adblock-rust engine.
//!
//! JNI contract for com.otonoj1301.ytcar.mod.BraveAdblockNative:
//!   nativeCreate(String rules) -> long
//!   nativeShouldBlock(long handle, String url, String sourceUrl,
//!                     String requestType, String method) -> int
//!   nativeDestroy(long handle) -> void
//!
//! nativeShouldBlock return values:
//!   1 = block
//!   0 = allow
//!  -1 = engine unavailable, malformed request or internal error.
//! The caller must treat -1 as a signal to use the legacy fallback.

use adblock::{
    Engine,
    lists::{FilterSet, ParseOptions},
    request::Request,
};
use jni::{
    JNIEnv,
    objects::{JClass, JString},
    sys::{jint, jlong},
};
use std::{
    collections::HashMap,
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{
        Arc, Mutex, OnceLock,
        atomic::{AtomicI64, Ordering},
    },
};

type SharedEngine = Arc<Mutex<Engine>>;

static NEXT_HANDLE: AtomicI64 = AtomicI64::new(1);
static ENGINES: OnceLock<Mutex<HashMap<i64, SharedEngine>>> = OnceLock::new();

fn registry() -> &'static Mutex<HashMap<i64, SharedEngine>> {
    ENGINES.get_or_init(|| Mutex::new(HashMap::new()))
}

fn string_from_java(\n    env: &mut JNIEnv<'_>,\n    value: JString<'_>,\n) -> Result<String, jni::errors::Error> {
    let java_str = env.get_string(&value)?;
    Ok(java_str.into())
}

fn create_engine(rule_text: String) -> Engine {
    let mut filter_set = FilterSet::new(false);
    if !rule_text.trim().is_empty() {
        filter_set.add_filter_list(rule_text, ParseOptions::default());
    }
    Engine::new_with_filter_set(filter_set)
}

fn insert_engine(engine: Engine) -> Result<i64, ()> {
    let handle = NEXT_HANDLE.fetch_add(1, Ordering::Relaxed);
    if handle <= 0 {
        return Err(());
    }
    let shared = Arc::new(Mutex::new(engine));
    let mut map = registry().lock().map_err(|_| ())?;
    map.insert(handle, shared);
    Ok(handle)
}

fn get_engine(handle: i64) -> Result<SharedEngine, ()> {
    if handle <= 0 {
        return Err(());
    }
    let map = registry().lock().map_err(|_| ())?;
    map.get(&handle).cloned().ok_or(())
}

fn remove_engine(handle: i64) {
    if handle <= 0 {
        return;
    }
    if let Ok(mut map) = registry().lock() {
        map.remove(&handle);
    }
}

fn should_block(
    handle: i64,
    url: &str,
    source_url: &str,
    request_type: &str,
    method: &str,
) -> Result<bool, ()> {
    let shared = get_engine(handle)?;
    let request = Request::new(url, source_url, request_type, method).map_err(|_| ())?;
    let engine = shared.lock().map_err(|_| ())?;
    Ok(engine.check_network_request(&request).should_block())
}

/// Initialize an immutable engine from newline-separated ABP/uBO-compatible rules.
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_otonoj1301_ytcar_mod_BraveAdblockNative_nativeCreate(
    mut env: JNIEnv,
    _class: JClass,
    rules: JString,
) -> jlong {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(rule_text) = string_from_java(&mut env, rules) else {
            return 0;
        };
        let engine = create_engine(rule_text);
        insert_engine(engine).unwrap_or(0) as jlong
    }))
    .unwrap_or(0)
}

/// Check a WebView request. See the module-level return-value contract.
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_otonoj1301_ytcar_mod_BraveAdblockNative_nativeShouldBlock(
    mut env: JNIEnv,
    _class: JClass,
    handle: jlong,
    url: JString,
    source_url: JString,
    request_type: JString,
    method: JString,
) -> jint {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(url) = string_from_java(&mut env, url) else {
            return -1;
        };
        let Ok(source_url) = string_from_java(&mut env, source_url) else {
            return -1;
        };
        let Ok(request_type) = string_from_java(&mut env, request_type) else {
            return -1;
        };
        let Ok(method) = string_from_java(&mut env, method) else {
            return -1;
        };

        match should_block(handle as i64, &url, &source_url, &request_type, &method) {
            Ok(true) => 1,
            Ok(false) => 0,
            Err(()) => -1,
        }
    }))
    .unwrap_or(-1)
}

/// Remove an engine. In-flight checks retain their Arc and complete safely.
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_otonoj1301_ytcar_mod_BraveAdblockNative_nativeDestroy(
    _env: JNIEnv,
    _class: JClass,
    handle: jlong,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| remove_engine(handle as i64)));
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::thread;

    const RULES: &str = "||ads.example^
@@||ads.example/allowed^
";

    fn test_engine() -> Engine {
        create_engine(RULES.to_string())
    }

    #[test]
    fn blocks_matching_network_rule() {
        let engine = test_engine();
        let request = Request::new(
            "https://ads.example/banner.js",
            "https://publisher.example/",
            "script",
            "GET",
        )
        .expect("request should parse");
        assert!(engine.check_network_request(&request).should_block());
    }

    #[test]
    fn honours_exception_rule() {
        let engine = test_engine();
        let request = Request::new(
            "https://ads.example/allowed/content.js",
            "https://publisher.example/",
            "script",
            "GET",
        )
        .expect("request should parse");
        assert!(!engine.check_network_request(&request).should_block());
    }

    #[test]
    fn rejects_invalid_url_without_panicking() {
        let engine = test_engine();
        assert!(Request::new("not a URL", "https://publisher.example/", "script", "GET").is_err());
        drop(engine);
    }

    #[test]
    fn engine_can_be_shared_across_threads_with_serialized_access() {
        let engine = Arc::new(Mutex::new(test_engine()));
        let mut workers = Vec::new();
        for _ in 0..4 {
            let engine = Arc::clone(&engine);
            workers.push(thread::spawn(move || {
                let request = Request::new(
                    "https://ads.example/banner.js",
                    "https://publisher.example/",
                    "script",
                    "GET",
                )
                .expect("request should parse");
                let guard = engine.lock().expect("engine mutex should not be poisoned");
                guard.check_network_request(&request).should_block()
            }));
        }
        for worker in workers {
            assert!(worker.join().expect("worker should not panic"));
        }
    }

    #[test]
    fn registry_handle_is_invalid_after_destroy() {
        let handle = insert_engine(test_engine()).expect("engine should register");
        assert!(get_engine(handle).is_ok());
        remove_engine(handle);
        assert!(get_engine(handle).is_err());
    }
}
