import Darwin
import Foundation

/// The engine's clock (ProcessInfo.systemUptime, seconds) as a host time, the unit CoreMIDI timestamps and
/// AVAudioTime take, so a repeat scheduled for a grid line plays exactly then.
enum HostClock {
    private static let ticksPerSecond: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return 1e9 * Double(info.denom) / Double(info.numer)
    }()

    /// - Parameter uptime: a time on the systemUptime clock (now or later)
    /// - Returns: the host time of that moment (now for a time already past)
    static func hostTime(_ uptime: Double) -> UInt64 {
        let ahead = max(0, uptime - ProcessInfo.processInfo.systemUptime)
        return mach_absolute_time() + UInt64(ahead * ticksPerSecond)
    }

    /// - Parameter host: a CoreMIDI / mach host time
    /// - Returns: the same moment in nanoseconds
    static func nanoseconds(_ host: UInt64) -> UInt64 { UInt64(Double(host) / ticksPerSecond * 1e9) }
}
