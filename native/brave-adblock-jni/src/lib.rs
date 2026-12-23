//! JNI bridge around Brave's adblock-rust engine.
//!
//! The filter engine is immutable after construction. A registry RwLock protects
//! handle lookup/removal; each request clones an Arc<Engine> and evaluates without
//! a global engine mutex, allowing concurrent WebView callbacks.

use adblock::{
    Engine,
    lists::{FilterSet, ParseOptions},
    request::Request,
};
use jni::{
    JNIEnv,
    objects::{JByteArray, JClass, JString},
    sys::{jint, jlong},
};
use std::{
    collections::HashMap,
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{
        Arc, OnceLock, RwLock,
        atomic::{AtomicI64, Ordering},
    },
};

type SharedEngine = Arc<Engine>;

static NEXT_HANDLE: AtomicI64 = AtomicI64::new(1);
static ENGINES: OnceLock<RwLock<HashMap<i64, SharedEngine>>> = OnceLock::new();

fn registry() -> &'static RwLock<HashMap<i64, SharedEngine>> {
    ENGINES.get_or_init(|| RwLock::new(HashMap::new()))
}

fn string_from_java(env: &mut JNIEnv<'_>, value: JString<'_>) -> Result<String, jni::errors::Error> {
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
    let mut map = registry().write().map_err(|_| ())?;
    map.insert(handle, Arc::new(engine));
    Ok(handle)
}

fn get_engine(handle: i64) -> Result<SharedEngine, ()> {
    if handle <= 0 {
        return Err(());
    }
    let map = registry().read().map_err(|_| ())?;
    map.get(&handle).cloned().ok_or(())
}

fn remove_engine(handle: i64) {
    if handle <= 0 {
        return;
    }
    if let Ok(mut map) = registry().write() {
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
    // Only hold the registry read lock long enough to clone the Arc.
    // Engine matching itself happens without a global lock.
    let engine = get_engine(handle)?;
    let request = Request::new(url, source_url, request_type, method).map_err(|_| ())?;
    Ok(engine.check_network_request(&request).should_block())
}

fn create_from_utf8_bytes(bytes: Vec<i8>) -> Result<Engine, ()> {
    let utf8: Vec<u8> = bytes.into_iter().map(|value| value as u8).collect();
    let text = String::from_utf8(utf8).map_err(|_| ())?;
    Ok(create_engine(text))
}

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
        insert_engine(create_engine(rule_text)).unwrap_or(0)
    }))
    .unwrap_or(0)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_otonoj1301_ytcar_mod_BraveAdblockNative_nativeCreateBytes(
    mut env: JNIEnv,
    _class: JClass,
    rules: JByteArray,
) -> jlong {
    catch_unwind(AssertUnwindSafe(|| {
        let Ok(length) = env.get_array_length(&rules) else {
            return 0;
        };
        if length <= 0 {
            return 0;
        }
        let mut bytes = vec![0i8; length as usize];
        if env.get_byte_array_region(&rules, 0, &mut bytes).is_err() {
            return 0;
        }
        let Ok(engine) = create_from_utf8_bytes(bytes) else {
            return 0;
        };
        insert_engine(engine).unwrap_or(0)
    }))
    .unwrap_or(0)
}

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

        match should_block(handle, &url, &source_url, &request_type, &method) {
            Ok(true) => 1,
            Ok(false) => 0,
            Err(()) => -1,
        }
    }))
    .unwrap_or(-1)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_otonoj1301_ytcar_mod_BraveAdblockNative_nativeDestroy(
    _env: JNIEnv,
    _class: JClass,
    handle: jlong,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| remove_engine(handle)));
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::thread;

    const RULES: &str = "||ads.example^\n@@||ads.example/allowed^\n";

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
        ).expect("request should parse");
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
        ).expect("request should parse");
        assert!(!engine.check_network_request(&request).should_block());
    }

    #[test]
    fn honours_first_party_context() {
        let request = Request::new(
            "https://cdn.publisher.example/player.js",
            "https://www.publisher.example/watch",
            "script",
            "GET",
        ).expect("request should parse");
        assert!(!request.is_third_party);
    }

    #[test]
    fn no_source_context_is_not_assumed_first_party() {
        let request = Request::new(
            "https://ads.example/banner.js",
            "",
            "script",
            "GET",
        ).expect("request should parse");
        assert!(request.is_third_party);
    }

    #[test]
    fn rejects_invalid_url_without_panicking() {
        assert!(Request::new(
            "not a URL",
            "https://publisher.example/",
            "script",
            "GET",
        ).is_err());
    }

    #[test]
    fn engine_can_be_shared_concurrently_without_global_engine_mutex() {
        let engine = Arc::new(test_engine());
        let mut workers = Vec::new();
        for _ in 0..16 {
            let engine = Arc::clone(&engine);
            workers.push(thread::spawn(move || {
                for _ in 0..100 {
                    let request = Request::new(
                        "https://ads.example/banner.js",
                        "https://publisher.example/",
                        "script",
                        "GET",
                    ).expect("request should parse");
                    assert!(engine.check_network_request(&request).should_block());
                }
            }));
        }
        for worker in workers {
            worker.join().expect("worker should not panic");
        }
    }

    #[test]
    fn registry_handle_is_invalid_after_destroy() {
        let handle = insert_engine(test_engine()).expect("engine should register");
        assert!(get_engine(handle).is_ok());
        remove_engine(handle);
        assert!(get_engine(handle).is_err());
    }

    #[test]
    fn allow_rules_are_not_overridden_by_legacy_path() {
        let engine = test_engine();
        let request = Request::new(
            "https://ads.example/allowed/content.js",
            "https://publisher.example/",
            "script",
            "GET",
        ).expect("request should parse");
        let result = engine.check_network_request(&request);
        assert!(!result.should_block());
        assert!(result.exception.is_some());
    }
}
