import AVFoundation
import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

// AVAssetWriter and every sample, pause and finish transition share the same serial queue.
nonisolated final class MediaWriter: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "io.github.laughmaker.myshot.media", qos: .userInitiated)
    let writer: AVAssetWriter, video: AVAssetWriterInput?, sound: AVAssetWriterInput?
    var first = CMTime.invalid, pausedAt: Double?, omitted = 0.0, closed = false, frames = 0
    var onFailure: (@Sendable (String) -> Void)?
    init(url: URL, size: CGSize?, audio: Bool, fps: Int = 30, high: Bool = false) throws {
        let pcm = size == nil && url.pathExtension == "mov"
        writer = try AVAssetWriter(outputURL: url, fileType: pcm ? .mov : size == nil ? .m4a : .mp4)
        if let size {
            let bitrate = max(600000, min(52_000_000, Int(size.width * size.height) * (high ? 9 : 5)))
            let options: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width),
                AVVideoHeightKey: Int(size.height),
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitrate, AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoMaxKeyFrameIntervalKey: fps * 2, AVVideoAllowFrameReorderingKey: false,
                ] as [String: Any],
            ]
            video = AVAssetWriterInput(mediaType: .video, outputSettings: options)
        } else {
            video = nil
        }
        sound =
            audio
            ? AVAssetWriterInput(mediaType: .audio, outputSettings: pcm ? MediaTool.pcm() : MediaTool.aac)
            : nil
        super.init()
        for input in [video, sound].compactMap({ $0 }) {
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw ShotError("系统无法创建录制轨道。") }
            writer.add(input)
        }
        guard writer.startWriting() else { throw writer.error ?? ShotError("录制文件初始化失败。") }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { onFailure?(error.localizedDescription) }
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType)
    {
        if type == .screen {
            if let info = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]], let value = info.first?[.status] as? Int,
                SCFrameStatus(rawValue: value) != .complete
            {
                return
            }
            if let video, buffer.imageBuffer != nil { append(buffer, to: video) }
        } else if type == .audio, let sound {
            append(buffer, to: sound)
        }
    }
    func append(_ sample: CMSampleBuffer, to input: AVAssetWriterInput) {
        guard !closed, pausedAt == nil, sample.isValid, sample.dataReadiness == .ready,
            writer.status == .writing
        else { return }
        if !first.isValid {
            first = sample.presentationTimeStamp
            writer.startSession(atSourceTime: first)
        }
        guard input.isReadyForMoreMediaData else { return }
        var payload = sample
        if omitted > 0 {
            let offset = CMTime(seconds: omitted, preferredTimescale: 1_000_000_000)
            guard var timing = try? sample.sampleTimingInfos() else { return }
            for i in timing.indices {
                timing[i].presentationTimeStamp = timing[i].presentationTimeStamp - offset
                if timing[i].decodeTimeStamp.isValid {
                    timing[i].decodeTimeStamp = timing[i].decodeTimeStamp - offset
                }
            }
            guard let adjusted = try? CMSampleBuffer(copying: sample, withNewTiming: timing) else { return }
            payload = adjusted
        }
        guard payload.presentationTimeStamp >= first else { return }
        if input.append(payload) {
            frames += 1
        } else if writer.status == .failed {
            onFailure?(writer.error?.localizedDescription ?? "无法写入录制文件")
        }
    }
    func pause(_ state: Bool) {
        queue.async {
            let now = CACurrentMediaTime()
            if state {
                self.pausedAt = now
            } else if let start = self.pausedAt {
                if self.first.isValid { self.omitted += now - start }
                self.pausedAt = nil
            }
        }
    }
    func finish(duration: Double) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            queue.async {
                self.closed = true
                guard self.frames > 0, self.writer.status == .writing else {
                    let issue = self.writer.error
                    self.writer.cancelWriting()
                    c.resume(throwing: issue ?? ShotError("未收到可录制的画面或声音。"))
                    return
                }
                if duration > 0 {
                    self.writer.endSession(
                        atSourceTime: self.first + CMTime(seconds: duration, preferredTimescale: 60000))
                }
                self.video?.markAsFinished()
                self.sound?.markAsFinished()
                self.writer.finishWriting {
                    if self.writer.status == .completed {
                        c.resume()
                    } else {
                        c.resume(throwing: self.writer.error ?? ShotError("录制文件未能正常完成。"))
                    }
                }
            }
        }
    }
}

nonisolated enum MediaTool {
    static var aac: [String: Any] {
        [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 160000,
        ]
    }
    static func export(_ asset: AVAsset, to url: URL, video: Bool, range: CMTimeRange? = nil) async throws {
        guard
            let session = AVAssetExportSession(
                asset: asset,
                presetName: video ? AVAssetExportPresetHighestQuality : AVAssetExportPresetAppleM4A)
        else { throw ShotError("无法创建音视频导出任务。") }
        if let range { session.timeRange = range }
        let type: AVFileType = video ? .mp4 : .m4a
        if #available(macOS 15.0, *) {
            try await session.export(to: url, as: type)
        } else {
            session.outputFileType = type
            session.outputURL = url
            await session.export()
            if session.status != .completed { throw session.error ?? ShotError("无法导出录制文件。") }
        }
    }
    static func mix(_ sources: [URL], into destination: URL, video: Bool) async throws {
        let mix = AVMutableComposition()
        var hasAudio = false
        var hasVideo = false
        for url in sources {
            let asset = AVURLAsset(url: url)
            for track in try await asset.load(.tracks) {
                let type = track.mediaType
                guard type == .audio || (type == .video && video) else { continue }
                let range = try await track.load(.timeRange)
                guard range.duration.seconds > 0 else { continue }
                guard
                    let target = mix.addMutableTrack(
                        withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
                else { throw ShotError("无法合并媒体轨道。") }
                try target.insertTimeRange(range, of: track, at: .zero)
                if type == .audio { hasAudio = true } else { hasVideo = true }
            }
        }
        guard video ? hasVideo : hasAudio else { throw ShotError("录制文件没有有效轨道。") }
        try await export(mix, to: destination, video: video)
    }
    static func pcm(bigEndian: Bool = false) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: bigEndian,
            AVLinearPCMIsNonInterleaved: false,
        ]
    }

    // Preserve PCM throughout the recording. Mix in chunks instead of decoding an AAC intermediate.
    @concurrent static func exportPCM(_ sources: [URL], to url: URL, mono: Bool = false, volume: Int = 100)
        async throws
    {
        let composition = AVMutableComposition()
        var channels = [AVCompositionTrack]()
        for source in sources {
            let asset = AVURLAsset(url: source)
            for input in try await asset.loadTracks(withMediaType: .audio) {
                let range = try await input.load(.timeRange)
                guard range.duration.seconds > 0,
                    let track = composition.addMutableTrack(
                        withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                else { throw ShotError("录音中没有有效声音。") }
                try track.insertTimeRange(range, of: input, at: .zero)
                channels.append(track)
            }
        }
        guard !channels.isEmpty,
            let format = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 48000, channels: 2, interleaved: true)
        else { throw ShotError("无法读取声音轨道。") }
        let reader = try AVAssetReader(asset: composition)
        let mix = AVAssetReaderAudioMixOutput(audioTracks: channels, audioSettings: pcm())
        guard reader.canAdd(mix) else { throw ShotError("无法合并录音。") }
        reader.add(mix)
        guard reader.startReading() else { throw reader.error ?? ShotError("无法读取录音。") }
        defer { if reader.status == .reading { reader.cancelReading() } }
        let suffix = url.pathExtension.lowercased()
        var settings = suffix == "m4a" ? aac : pcm(bigEndian: suffix == "aiff")
        settings[AVNumberOfChannelsKey] = mono ? 1 : 2
        let output = try AVAudioFile(
            forWriting: url, settings: settings, commonFormat: .pcmFormatInt16, interleaved: true)
        let gain = max(0, min(200, volume))
        var written = false
        while let sample = mix.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let count = sample.numSamples
            guard count > 0 else { continue }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))
            else { throw ShotError("无法创建录音缓冲区。") }
            buffer.frameLength = AVAudioFrameCount(count)
            guard
                CMSampleBufferCopyPCMDataIntoAudioBufferList(
                    sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList) == noErr
            else { throw ShotError("无法转换录音采样。") }
            if mono || gain != 100 {
                guard let samples = buffer.int16ChannelData?[0],
                    let adjusted = AVAudioPCMBuffer(
                        pcmFormat: output.processingFormat, frameCapacity: AVAudioFrameCount(count)),
                    let dest = adjusted.int16ChannelData?[0]
                else { throw ShotError("无法调整录音音量。") }
                adjusted.frameLength = AVAudioFrameCount(count)
                if mono {
                    for index in 0..<count {
                        let sum = Int(samples[index * 2]) + Int(samples[index * 2 + 1])
                        dest[index] = Int16(clamping: sum * gain / 200)
                    }
                } else {
                    for index in 0..<(count * 2) {
                        dest[index] = Int16(clamping: Int(samples[index]) * gain / 100)
                    }
                }
                try output.write(from: adjusted)
            } else {
                try output.write(from: buffer)
            }
            written = true
        }
        guard written, reader.status == .completed else { throw reader.error ?? ShotError("未能完整写入录音。") }
    }
    static func gif(_ movie: URL, to url: URL, fps: Int) async throws {
        let asset = AVURLAsset(url: movie)
        let duration = try await asset.load(.duration).seconds
        let n = max(1, Int((min(60, duration) * Double(fps)).rounded(.up)))
        guard
            let writer = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.gif.identifier as CFString, n, nil)
        else { throw ShotError("无法创建 GIF。") }
        CGImageDestinationSetProperties(
            writer, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        // An unbounded look-back lets AVFoundation return the same keyframe for every
        // request in a GOP. Sample the image actually displayed at each GIF timestamp.
        generator.requestedTimeToleranceAfter = .zero
        generator.requestedTimeToleranceBefore = .zero
        let delay = 1 / Double(fps)
        let props =
            [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay,
                ]
            ] as CFDictionary
        for frame in 0..<n {
            let time = CMTime(seconds: Double(frame) * delay, preferredTimescale: 600)
            let image = try await generator.image(at: time).image
            autoreleasepool { CGImageDestinationAddImage(writer, image, props) }
        }
        if !CGImageDestinationFinalize(writer) { throw ShotError("无法写入 GIF 文件。") }
    }
}
