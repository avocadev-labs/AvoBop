import AudioToolbox
import CoreAudio
import Foundation
import os

/// An audio device that can record, as CoreAudio lists it.
struct InputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let channels: Int

    /// Every device with input channels, in CoreAudio's order.
    static func all() -> [InputDevice] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            let channels = inputChannels(id)
            guard channels > 0, let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            return InputDevice(id: id, uid: uid, name: name, channels: channels)
        }
    }

    /// The system's default input, nil when there is none.
    static func defaultInput() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr && id != 0 ? id : nil
    }

    private static func inputChannels(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}

/// Records one input device (an input-only AUHAL, so the Mac's drum sound and its output are never touched) and
/// turns it into level slices on the engine's clock for SoundCheck (D20). The audio thread only renders and appends.
final class AudioInput {
    enum Failure: Error, CustomStringConvertible {
        case unit(String, OSStatus)
        var description: String {
            switch self { case .unit(let step, let status): return "\(step) failed (\(status))" }
        }
    }

    let device: InputDevice
    /// 1-based channel to listen to; nil = the loudest of all.
    let channel: Int?
    private var unit: AudioUnit?
    private var buffers: [UnsafeMutablePointer<Float>] = []
    private var list: UnsafeMutableAudioBufferListPointer?
    private var sampleRate = 48_000.0
    /// Seconds between the sound at the converter and the callback's timestamp (device latency + safety offset).
    private var inputLatency = 0.0
    private let frames = OSAllocatedUnfairLock(initialState: [LevelFrame]())

    /// - Parameters:
    ///   - device: what to record
    ///   - channel: 1-based channel, nil = all
    init(device: InputDevice, channel: Int?) {
        self.device = device
        self.channel = channel.flatMap { (1...device.channels).contains($0) ? $0 : nil }
    }

    deinit { stop() }

    /// Opens the device and starts recording.
    func start() throws {
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
                                             componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &desc) else { throw Failure.unit("find AUHAL", -1) }
        var made: AudioUnit?
        try check(AudioComponentInstanceNew(component, &made), "open AUHAL")
        guard let unit = made else { throw Failure.unit("open AUHAL", -1) }
        self.unit = unit
        var on: UInt32 = 1, off: UInt32 = 0, id = device.id
        try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &on, 4), "enable input")
        try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &off, 4), "disable output")
        try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id,
                                       UInt32(MemoryLayout<AudioDeviceID>.size)), "select \(device.name)")
        var hardware = AudioStreamBasicDescription(), size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hardware, &size), "read format")
        sampleRate = hardware.mSampleRate > 0 ? hardware.mSampleRate : 48_000
        let channels = max(1, Int(hardware.mChannelsPerFrame))
        var client = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32, mReserved: 0)
        try check(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &client, size), "set format")
        allocate(channels)
        inputLatency = Double(AudioInput.deviceFrames(device.id, kAudioDevicePropertyLatency)
                              + AudioInput.deviceFrames(device.id, kAudioDevicePropertySafetyOffset)) / sampleRate
        var callback = AURenderCallbackStruct(inputProc: AudioInput.render, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        try check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &callback,
                                       UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "set callback")
        try check(AudioUnitInitialize(unit), "initialize")
        try check(AudioOutputUnitStart(unit), "start")
    }

    /// Stops recording and closes the device.
    func stop() {
        guard let unit else { return }
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
        self.unit = nil
        buffers.forEach { $0.deallocate() }
        buffers = []
        list.map { free($0.unsafeMutablePointer) }
        list = nil
    }

    /// The slices recorded since the last call, oldest first.
    func drain() -> [LevelFrame] {
        frames.withLock { f in defer { f.removeAll(keepingCapacity: true) }; return f }
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        guard status == noErr else { stop(); throw Failure.unit(step, status) }
    }

    private func allocate(_ channels: Int) {
        let list = AudioBufferList.allocate(maximumBuffers: channels)
        buffers = (0..<channels).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: AppConstants.SoundCheck.maxFrames) }
        for (i, b) in buffers.enumerated() {
            list[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: UnsafeMutableRawPointer(b))
        }
        self.list = list
    }

    private static func deviceFrames(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : 0
    }

    private static let render: AURenderCallback = { refCon, flags, timeStamp, bus, frameCount, _ in
        let input = Unmanaged<AudioInput>.fromOpaque(refCon).takeUnretainedValue()
        return input.capture(flags, timeStamp, bus, frameCount)
    }

    /// Audio thread: renders the slice and appends one LevelFrame per `sliceFrames`.
    private func capture(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, _ timeStamp: UnsafePointer<AudioTimeStamp>,
                         _ bus: UInt32, _ frameCount: UInt32) -> OSStatus {
        guard let unit, let list, Int(frameCount) <= AppConstants.SoundCheck.maxFrames else { return noErr }
        for i in 0..<list.count { list[i].mDataByteSize = frameCount * 4 }
        let status = AudioUnitRender(unit, flags, timeStamp, bus, frameCount, list.unsafeMutablePointer)
        guard status == noErr else { return status }
        let start = HostClock.uptime(timeStamp.pointee.mHostTime) - inputLatency
        let listened = channel.map { [buffers[$0 - 1]] } ?? buffers
        let slice = AppConstants.SoundCheck.sliceFrames, count = Int(frameCount)
        var out: [LevelFrame] = []
        out.reserveCapacity(count / slice + 1)
        for from in stride(from: 0, to: count, by: slice) {
            let to = min(count, from + slice)
            var peak: Float = 0
            for b in listened { for i in from..<to { peak = max(peak, abs(b[i])) } }
            out.append(LevelFrame(time: start + Double(from) / sampleRate, peak: peak))
        }
        let sliced = out
        frames.withLock { f in
            f.append(contentsOf: sliced)
            if f.count > AppConstants.SoundCheck.keptFrames { f.removeFirst(f.count - AppConstants.SoundCheck.keptFrames) }
        }
        return noErr
    }
}
