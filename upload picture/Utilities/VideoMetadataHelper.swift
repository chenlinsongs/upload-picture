import Foundation
import AVFoundation
import Photos

// MARK: - 视频元数据处理工具
class VideoMetadataHelper {
    // 完整的视频元数据结构
    struct CompleteMetadata: Codable {
        // 基本信息
        let duration: Double
        let fileSize: Int64
        let creationDate: String?
        
        // 视频轨道信息
        let videoWidth: Int?
        let videoHeight: Int?
        let videoCodec: String?
        let videoBitrate: Int?
        let frameRate: Double?
        
        // 音频轨道信息
        let audioCodec: String?
        let audioBitrate: Int?
        let audioChannels: Int?
        let audioSampleRate: Double?
        
        // GPS位置
        let gpsLatitude: Double?
        let gpsLongitude: Double?
        let gpsAltitude: Double?
        
        // 设备信息
        let make: String?  // 制造商
        let model: String?  // 设备型号
        let software: String?  // 软件版本
        
        // QuickTime元数据
        let metadata: [String: String]?
        
        // 可用的元数据格式列表
        let availableMetadataFormats: [String]?
    }
    
    // 提取完整的视频元数据（可序列化为JSON）
    static func extractCompleteMetadata(from videoURL: URL, asset: PHAsset? = nil) async -> CompleteMetadata {
        let avAsset = AVURLAsset(url: videoURL)
        
        // 基本信息
        let duration = try? await avAsset.load(.duration).seconds
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? Int64) ?? 0
        
        // 创建日期（优先使用PHAsset的creationDate）
        var creationDateString: String?
        if let assetCreationDate = asset?.creationDate {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            creationDateString = formatter.string(from: assetCreationDate)
        } else if let date = await extractCreationDate(from: videoURL) {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            creationDateString = formatter.string(from: date)
        }
        
        // 视频轨道信息
        var videoWidth: Int?
        var videoHeight: Int?
        var videoCodec: String?
        var videoBitrate: Int?
        var frameRate: Double?
        
        if let videoTracks = try? await avAsset.loadTracks(withMediaType: .video), let videoTrack = videoTracks.first {
            if let size = try? await videoTrack.load(.naturalSize) {
                videoWidth = Int(size.width)
                videoHeight = Int(size.height)
            }
            
            // 编码格式
            if let formatDescriptions = try? await videoTrack.load(.formatDescriptions) {
                for description in formatDescriptions {
                    let codecType = CMFormatDescriptionGetMediaSubType(description)
                    videoCodec = fourCharCodeToString(codecType)
                }
            }
            
            // 比特率
            if let dataRate = try? await videoTrack.load(.estimatedDataRate) {
                videoBitrate = Int(dataRate)
            }
            
            // 帧率
            if let nominalFrameRate = try? await videoTrack.load(.nominalFrameRate) {
                frameRate = Double(nominalFrameRate)
            }
        }
        
        // 音频轨道信息
        var audioCodec: String?
        var audioBitrate: Int?
        var audioChannels: Int?
        var audioSampleRate: Double?
        
        if let audioTracks = try? await avAsset.loadTracks(withMediaType: .audio), let audioTrack = audioTracks.first {
            // 编码格式
            if let formatDescriptions = try? await audioTrack.load(.formatDescriptions) {
                for description in formatDescriptions {
                    let codecType = CMFormatDescriptionGetMediaSubType(description)
                    audioCodec = fourCharCodeToString(codecType)
                    
                    // 音频参数
                    if let basicDescription = CMAudioFormatDescriptionGetStreamBasicDescription(description) {
                        audioChannels = Int(basicDescription.pointee.mChannelsPerFrame)
                        audioSampleRate = basicDescription.pointee.mSampleRate
                    }
                }
            }
            
            // 比特率
            if let dataRate = try? await audioTrack.load(.estimatedDataRate) {
                audioBitrate = Int(dataRate)
            }
        }
        
        // GPS位置
        var gpsLatitude: Double?
        var gpsLongitude: Double?
        var gpsAltitude: Double?
        
        if let location = await extractGPSLocation(from: videoURL) {
            gpsLatitude = location.latitude
            gpsLongitude = location.longitude
        }
        
        // 从元数据提取GPS高度
        if let commonMetadata = try? await avAsset.load(.commonMetadata) {
            for item in commonMetadata {
                if let key = item.key as? String, key.contains("altitude") || key.contains("Altitude") {
                    if let numberValue = try? await item.load(.value) as? NSNumber {
                        gpsAltitude = numberValue.doubleValue
                    }
                }
            }
        }
        
        // 设备信息
        var make: String?
        var model: String?
        var software: String?
        
        if let commonMetadata = try? await avAsset.load(.commonMetadata) {
            for item in commonMetadata {
                if item.commonKey == .commonKeyMake {
                    make = try? await item.load(.stringValue)
                } else if item.commonKey == .commonKeyModel {
                    model = try? await item.load(.stringValue)
                } else if item.commonKey == .commonKeySoftware {
                    software = try? await item.load(.stringValue)
                }
            }
        }
        
        // QuickTime元数据（转换为可序列化的字典）
        var metadataDict: [String: String] = [:]
        if let commonMetadata = try? await avAsset.load(.commonMetadata) {
            for item in commonMetadata {
                let key = item.commonKey?.rawValue ?? (item.key as? String)
                if let key = key {
                    if let stringValue = try? await item.load(.stringValue) {
                        metadataDict[key] = stringValue
                    } else if let numberValue = try? await item.load(.value) as? NSNumber {
                        metadataDict[key] = numberValue.description
                    } else if let dateValue = try? await item.load(.dateValue) {
                        metadataDict[key] = dateValue.description
                    }
                }
            }
        }
        
        // 所有格式的元数据
        if let availableFormats = try? await avAsset.load(.availableMetadataFormats) {
            for format in availableFormats {
                let items = try? await avAsset.loadMetadata(for: format)
                if let items = items {
                    for item in items {
                        if let key = item.key as? String {
                            if let stringValue = try? await item.load(.stringValue) {
                                metadataDict["\(format).\(key)"] = stringValue
                            } else if let numberValue = try? await item.load(.value) as? NSNumber {
                                metadataDict["\(format).\(key)"] = numberValue.description
                            }
                        }
                    }
                }
            }
        }
        
        // 可用的元数据格式列表
        let availableFormats = (try? await avAsset.load(.availableMetadataFormats))?.map { $0.rawValue } ?? []
        
        return CompleteMetadata(
            duration: duration ?? 0,
            fileSize: fileSize,
            creationDate: creationDateString,
            videoWidth: videoWidth,
            videoHeight: videoHeight,
            videoCodec: videoCodec,
            videoBitrate: videoBitrate,
            frameRate: frameRate,
            audioCodec: audioCodec,
            audioBitrate: audioBitrate,
            audioChannels: audioChannels,
            audioSampleRate: audioSampleRate,
            gpsLatitude: gpsLatitude,
            gpsLongitude: gpsLongitude,
            gpsAltitude: gpsAltitude,
            make: make,
            model: model,
            software: software,
            metadata: metadataDict.isEmpty ? nil : metadataDict,
            availableMetadataFormats: availableFormats.isEmpty ? nil : availableFormats
        )
    }
    
    // 从视频URL提取元数据（保留原有方法）
    static func extractMetadata(from videoURL: URL) async -> [String: Any]? {
        let asset = AVURLAsset(url: videoURL)
        var metadata: [String: Any] = [:]
        
        // 提取通用元数据
        if let commonMetadata = try? await asset.load(.commonMetadata) {
            for item in commonMetadata {
                if let key = item.commonKey?.rawValue,
                   let value = try? await item.load(.value) {
                    metadata[key] = value
                }
            }
        }
        
        // 提取QuickTime元数据
        if let availableFormats = try? await asset.load(.availableMetadataFormats) {
            for format in availableFormats {
                if let items = try? await asset.loadMetadata(for: format) {
                    for item in items {
                        if let key = item.key as? String,
                           let value = try? await item.load(.value) {
                            metadata[key] = value
                        }
                    }
                }
            }
        }
        
        return metadata.isEmpty ? nil : metadata
    }
    
    // 提取创建时间
    static func extractCreationDate(from videoURL: URL) async -> Date? {
        let asset = AVURLAsset(url: videoURL)
        
        // 方法1: 从commonMetadata获取
        if let commonMetadata = try? await asset.load(.commonMetadata) {
            for item in commonMetadata {
                if item.commonKey == .commonKeyCreationDate {
                    if let dateString = try? await item.load(.stringValue) {
                        let formatter = ISO8601DateFormatter()
                        return formatter.date(from: dateString)
                    } else if let date = try? await item.load(.dateValue) {
                        return date
                    }
                }
            }
        }
        
        // 方法2: 从文件属性获取
        if let attributes = try? FileManager.default.attributesOfItem(atPath: videoURL.path),
           let creationDate = attributes[.creationDate] as? Date {
            return creationDate
        }
        
        return nil
    }
    
    // 提取GPS位置信息
    static func extractGPSLocation(from videoURL: URL) async -> (latitude: Double, longitude: Double)? {
        let asset = AVURLAsset(url: videoURL)
        
        if let commonMetadata = try? await asset.load(.commonMetadata) {
            for item in commonMetadata {
                if item.commonKey == .commonKeyLocation {
                    if let locationString = try? await item.load(.stringValue) {
                        // 解析位置字符串 (格式: "+37.7749-122.4194/")
                        return parseLocationString(locationString)
                    }
                }
            }
        }
        
        // QuickTime格式的GPS
        if let availableFormats = try? await asset.load(.availableMetadataFormats) {
            for format in availableFormats {
                if let items = try? await asset.loadMetadata(for: format) {
                    for item in items {
                        if let key = item.key as? String {
                            if key.contains("GPS") || key.contains("location") {
                                if let value = try? await item.load(.value) {
                                    print("GPS元数据: \(key) = \(value)")
                                }
                            }
                        }
                    }
                }
            }
        }
        
        return nil
    }
    
    // 解析位置字符串
    private static func parseLocationString(_ locationString: String) -> (latitude: Double, longitude: Double)? {
        // QuickTime位置格式: "+37.7749-122.4194/" 或类似格式
        let cleanString = locationString.replacingOccurrences(of: "/", with: "")
        
        // 尝试正则匹配
        let pattern = "([+-]?\\d+\\.?\\d*)([+-]\\d+\\.?\\d*)"
        if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
            let nsString = cleanString as NSString
            let results = regex.matches(in: cleanString, options: [], range: NSRange(location: 0, length: nsString.length))
            
            if let match = results.first, match.numberOfRanges >= 3 {
                let latString = nsString.substring(with: match.range(at: 1))
                let lonString = nsString.substring(with: match.range(at: 2))
                
                if let lat = Double(latString), let lon = Double(lonString) {
                    return (lat, lon)
                }
            }
        }
        
        return nil
    }
    
    // 提取视频信息（分辨率、时长、编码等）
    static func extractVideoInfo(from videoURL: URL) async -> (duration: Double, width: Int, height: Int, codec: String?)? {
        let asset = AVURLAsset(url: videoURL)
        
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first else {
            return nil
        }
        
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let size = (try? await track.load(.naturalSize)) ?? .zero
        let width = Int(size.width)
        let height = Int(size.height)
        
        // 提取编码格式
        var codec: String?
        if let formatDescriptions = try? await track.load(.formatDescriptions) {
            for description in formatDescriptions {
                let codecType = CMFormatDescriptionGetMediaSubType(description)
                codec = fourCharCodeToString(codecType)
            }
        }
        
        return (duration, width, height, codec)
    }
    
    // 将FourCC转换为字符串
    private static func fourCharCodeToString(_ code: FourCharCode) -> String {
        let bytes: [CChar] = [
            CChar((code >> 24) & 0xff),
            CChar((code >> 16) & 0xff),
            CChar((code >> 8) & 0xff),
            CChar(code & 0xff),
            0
        ]
        return String(cString: bytes)
    }
    
    // 打印视频元数据信息（用于调试）
    static func printMetadata(from videoURL: URL) async {
        print("🎬 视频元数据信息:")
        print("   文件: \(videoURL.lastPathComponent)")
        
        // 创建时间
        if let creationDate = await extractCreationDate(from: videoURL) {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            print("   📅 创建时间: \(formatter.string(from: creationDate))")
        } else {
            print("   ⚠️ 未找到创建时间")
        }
        
        // GPS位置
        if let gps = await extractGPSLocation(from: videoURL) {
            print("   📍 GPS位置: 纬度 \(gps.latitude), 经度 \(gps.longitude)")
        }
        
        // 视频信息
        if let info = await extractVideoInfo(from: videoURL) {
            print("   📐 分辨率: \(info.width) x \(info.height)")
            print("   ⏱️ 时长: \(String(format: "%.1f", info.duration))秒")
            if let codec = info.codec {
                print("   🎞️ 编码: \(codec)")
            }
        }
        
        // 其他元数据
        let asset = AVURLAsset(url: videoURL)
        if let commonMetadata = try? await asset.load(.commonMetadata) {
            print("   📦 元数据项数: \(commonMetadata.count)")
            
            // 详细元数据（可选）
            for item in commonMetadata {
                if let key = item.commonKey?.rawValue {
                    let stringValue = try? await item.load(.stringValue)
                    let numberValue = try? await item.load(.value) as? NSNumber
                    let dateValue = try? await item.load(.dateValue)
                    
                    if let value = stringValue ?? numberValue?.description ?? dateValue?.description {
                        print("   ℹ️ \(key): \(value)")
                    }
                }
            }
        }
    }
    
    // 检查视频是否包含元数据
    static func hasMetadata(in videoURL: URL) async -> Bool {
        let asset = AVURLAsset(url: videoURL)
        let commonMetadata = (try? await asset.load(.commonMetadata)) ?? []
        let metadata = (try? await asset.load(.metadata)) ?? []
        return !commonMetadata.isEmpty || !metadata.isEmpty
    }
    
    // 检查是否包含创建时间
    static func hasCreationDate(in videoURL: URL) async -> Bool {
        return await extractCreationDate(from: videoURL) != nil
    }
}





