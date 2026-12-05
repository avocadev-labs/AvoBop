import Foundation

/// `--sound-probe [seconds] [device name part] [channel]`: lists the inputs, records one and prints its level and
/// the sounds SoundCheck finds, without the window (D20 check on real hardware).
enum SoundProbe {
    static func run(_ args: [String]) -> Int32 {
        let devices = InputDevice.all()
        for d in devices { print("input  \(d.name)  (\(d.channels) ch)  uid \(d.uid)") }
        let seconds = args.first.flatMap(Double.init) ?? 3
        let part = args.count > 1 ? args[1].lowercased() : ""
        let channel = args.count > 2 ? Int(args[2]) : nil
        let pick = part.isEmpty ? InputDevice.defaultInput().flatMap { id in devices.first { $0.id == id } }
                                : devices.first { $0.name.lowercased().contains(part) }
        guard let device = pick else { print("no matching input"); return 1 }
        let input = AudioInput(device: device, channel: channel)
        do { try input.start() } catch { print("\(device.name): \(error)"); return 1 }
        print("recording \(device.name) channel \(channel.map(String.init) ?? "ALL") for \(seconds) s")
        var check = SoundCheck(), slices = 0, loudest = SoundCheck.floorDb
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            let frames = input.drain()
            slices += frames.count
            loudest = max(loudest, frames.map { SoundCheck.decibels($0.peak) }.max() ?? loudest)
            check.audio(frames)
            check.evaluate(now: LiveSnapshot.now())
            print(String(format: "  level %6.1f dB  (slices so far %d)", check.levelDb, slices))
        }
        input.stop()
        print(String(format: "slices %d, loudest %.1f dB, sounds with no strike %d", slices, loudest, check.strays))
        return slices > 0 ? 0 : 1
    }
}
