#!/usr/bin/env python3
"""Compile and execute the production analytics helper with a fake SDK.
No real network call, notification, client configuration or production event is sent."""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
manager = (root / 'NotiForward/App/AnalyticsManager.swift').read_text().replace('import Aptabase\n', '', 1)
# All analytics calls must pass the fixed event enum, never arbitrary properties.
all_sources = '\n'.join(p.read_text() for p in (root / 'NotiForward').rglob('*.swift'))
assert all_sources.count('Aptabase.shared.trackEvent(') == 1
assert 'Aptabase.shared.trackEvent(event.rawValue)' in manager
assert 'func track(_ event: Event)' in manager
assert 'func trackOncePerDay(_ event: Event)' in manager

stub = '''import Foundation
@MainActor final class Aptabase {
    static let shared = Aptabase()
    var events: [String] = []
    var initialized = false
    func initialize(appKey: String, with options: InitOptions) {
        precondition(options.host == "https://appstats.ct106.cc")
        initialized = true
    }
    func trackEvent(_ event: String) { precondition(initialized); events.append(event) }
    func flush() {}
}
struct InitOptions { let host: String }
'''
fixture = '''
@main struct AnalyticsTests {
    @MainActor static func main() {
        let defaults = UserDefaults.standard
        let key = "anonymousAnalyticsDay.forwarding_succeeded"
        let previous = defaults.object(forKey: key)
        defer { if let previous { defaults.set(previous, forKey: key) } else { defaults.removeObject(forKey: key) } }
        defaults.removeObject(forKey: key)
        let analytics = AnalyticsManager.shared
        analytics.track(.test_notification_sent)
        precondition(Aptabase.shared.events.isEmpty)
        analytics.start()
        analytics.start()
#if DEBUG
        analytics.track(.app_started)
        analytics.trackOncePerDay(.forwarding_succeeded)
        precondition(Aptabase.shared.events.isEmpty && !Aptabase.shared.initialized)
#else
        precondition(Aptabase.shared.events == ["app_started"])
        analytics.trackOncePerDay(.forwarding_succeeded)
        analytics.trackOncePerDay(.forwarding_succeeded)
        precondition(Aptabase.shared.events == ["app_started", "forwarding_succeeded"])
        defaults.set(Date().addingTimeInterval(-2 * 86400), forKey: key)
        analytics.trackOncePerDay(.forwarding_succeeded)
        precondition(Aptabase.shared.events == ["app_started", "forwarding_succeeded", "forwarding_succeeded"])
        for event in AnalyticsManager.Event.allCases { analytics.track(event) }
        precondition(Set(AnalyticsManager.Event.allCases.map(\\.rawValue)).count == AnalyticsManager.Event.allCases.count)
#endif
        print("PASS: anonymous event schema, initialized/debug gate, daily de-duplication (\\(AnalyticsManager.Event.allCases.count) event types)")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='notiforward-analytics-test-') as tmp:
    src = Path(tmp) / 'AnalyticsTests.swift'
    src.write_text(stub + manager + fixture)
    for config in ('release', 'debug'):
        executable = Path(tmp) / ('test-' + config)
        flags = ['-D', 'DEBUG'] if config == 'debug' else []
        subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-parse-as-library', str(src), '-o', str(executable)] + flags, check=True)
        subprocess.run([str(executable)], check=True)
