// Modified by Kotoba: use a microphone-only AVCaptureSession, select the
// input per recording, and handle interruption without rerouting system audio.
// Adapted from Third Intelligence's LiveMicrophone.swift (Apache-2.0).
import AVFoundation
import CoreAudio

struct MicChoice: Equatable, Identifiable {
    let id: String
    let name: String
    let transport: UInt32
    var bluetooth: Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }
    static func devices() -> [MicChoice] {
        AVCaptureDevice.DiscoverySession(deviceTypes:[.microphone,.external],mediaType:.audio,position:.unspecified)
            .devices.filter { $0.hasMediaType(.audio) && $0.isConnected }
            .map { MicChoice(id:$0.uniqueID,name:$0.localizedName,transport:UInt32(bitPattern:$0.transportType)) }
    }
    static func resolve(_ devices:[MicChoice],selected:String,system:String?,meeting:Bool) -> MicChoice? {
        let builtIn = devices.first { $0.transport == kAudioDeviceTransportTypeBuiltIn }
        let current = devices.first { $0.id == system }
        if !selected.isEmpty {
            guard let requested = devices.first(where:{ $0.id == selected }) else { return nil }
            return meeting && requested.bluetooth ? builtIn : requested
        }
        if meeting, let builtIn { return builtIn }
        if let current, !current.bluetooth { return current }
        return builtIn ?? (meeting ? nil : current)
    }
}

final class LiveMicrophone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    var onLevel: ((Float) -> Void)?
    var onFailure: (() -> Void)?
    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let audioQueue = DispatchQueue(label:"jp.kotoba.microphone",qos:.userInitiated)
    private let lock = NSLock()
    private var samples: [Float] = []
    private var converter: AVAudioConverter?
    private let format = AVAudioFormat(standardFormatWithSampleRate:16000,channels:1)!
    private var observers: [NSObjectProtocol] = []

    func start(sampleRate: Int, deviceID:String) throws {
        guard let device = AVCaptureDevice(uniqueID:deviceID), device.isConnected,
              device.hasMediaType(.audio), !device.isSuspended,
              Double(sampleRate) == format.sampleRate
        else { throw CocoaError(.fileNoSuchFile) }
        let input = try AVCaptureDeviceInput(device:device)
        guard session.canAddInput(input) else { throw CocoaError(.featureUnsupported) }
        session.addInput(input)
        guard session.canAddOutput(output) else { throw CocoaError(.featureUnsupported) }
        session.addOutput(output)
        output.setSampleBufferDelegate(self,queue:audioQueue)
        let center = NotificationCenter.default
        for (name,object) in [(AVCaptureSession.runtimeErrorNotification,session as AnyObject),
                              (AVCaptureSession.wasInterruptedNotification,session as AnyObject),
                              (AVCaptureDevice.wasDisconnectedNotification,device as AnyObject)] {
            observers.append(center.addObserver(forName:name,object:object,queue:nil) { [weak self] _ in self?.onFailure?() })
        }
        session.startRunning()
        guard session.isRunning else { _ = stop(); throw CocoaError(.featureUnsupported) }
    }

    func stop() -> [Float] {
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll()
        output.setSampleBufferDelegate(nil,queue:nil)
        if session.isRunning { session.stopRunning() }
        audioQueue.sync {}
        for input in session.inputs { session.removeInput(input) }
        return audioSoFar()
    }

    func captureOutput(_ output:AVCaptureOutput, didOutput sampleBuffer:CMSampleBuffer, from connection:AVCaptureConnection) {
        consume(sampleBuffer)
    }

    func consume(_ sampleBuffer:CMSampleBuffer) {
        let count = CMSampleBufferGetNumSamples(sampleBuffer)
        guard count > 0, let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              asbd.pointee.mFormatID == kAudioFormatLinearPCM,
              let source = AVAudioFormat(streamDescription:asbd),
              let pcm = AVAudioPCMBuffer(pcmFormat:source,frameCapacity:AVAudioFrameCount(count))
        else { onFailure?(); return }
        pcm.frameLength = AVAudioFrameCount(count)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer,at:0,frameCount:Int32(count),into:pcm.mutableAudioBufferList) == noErr
        else { onFailure?(); return }
        append(pcm)
    }

    func audioSoFar() -> [Float] { lock.withLock { samples } }

    /// Returns any new audio samples captured since `offset` (for live `StreamSession.push`).
    func audioSince(_ offset: Int) -> [Float] {
        lock.withLock {
            guard offset < samples.count else { return [] }
            return Array(samples[offset...])
        }
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
        }
        guard let converter else { return }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var given = false
        var error: NSError?
        // One input buffer per call; `.noDataNow` keeps the resampler's state for the next.
        converter.convert(to: out, error: &error) { _, status in
            if given {
                status.pointee = .noDataNow
                return nil
            }
            given = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let data = out.floatChannelData, out.frameLength > 0 else { return }
        let chunk = Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength)))
        lock.withLock { samples += chunk }
        // iOS delivers about 100 ms per buffer: a level per 40 ms keeps the waveform smooth.
        let block = Int(format.sampleRate * 0.04)
        for start in stride(from: 0, to: chunk.count, by: block) {
            let part = chunk[start..<min(start + block, chunk.count)]
            let power = part.reduce(Float(0)) { $0 + $1 * $1 } / Float(part.count)
            let decibels = 10 * log10(max(power, 1e-10))
            onLevel?(min(max((decibels + 55) / 45, 0), 1))  // -55 dB (a quiet room) to -10 dB
        }
    }
}
