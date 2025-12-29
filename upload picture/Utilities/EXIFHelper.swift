import Foundation
import Photos
import ImageIO

// MARK: - EXIF 数据处理工具
class EXIFHelper {
    // 完整的图片元数据结构
    struct CompleteMetadata: Codable {
        // 基本信息
        let fileSize: Int64
        let creationDate: String?  // 🔑 从PHAsset获取的真实创建时间
        
        // 图片尺寸
        let pixelWidth: Int?
        let pixelHeight: Int?
        let orientation: Int?  // EXIF方向
        
        // 拍摄信息
        let dateTimeOriginal: String?  // EXIF中的拍摄时间
        let dateTimeDigitized: String?
        
        // GPS位置
        let gpsLatitude: Double?
        let gpsLongitude: Double?
        let gpsAltitude: Double?
        
        // 相机信息
        let make: String?  // 相机制造商
        let model: String?  // 相机型号
        let lensMake: String?
        let lensModel: String?
        
        // 拍摄参数
        let fNumber: Double?  // 光圈值
        let exposureTime: String?  // 曝光时间
        let iso: Int?  // ISO感光度
        let focalLength: Double?  // 焦距
        let flash: String?  // 闪光灯
        
        // 颜色空间和格式
        let colorSpace: String?
        let profileName: String?
        let dpiWidth: Int?
        let dpiHeight: Int?
        
        // 软件信息
        let software: String?
        
        // 完整EXIF数据
        let exifData: [String: String]?
    }
    
    // 提取完整的图片元数据
    static func extractCompleteMetadata(from imageData: Data, asset: PHAsset? = nil) -> CompleteMetadata {
        let fileSize = Int64(imageData.count)
        
        // 创建日期（优先使用PHAsset的creationDate）
        var creationDateString: String?
        if let assetCreationDate = asset?.creationDate {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            creationDateString = formatter.string(from: assetCreationDate)
        }
        
        // 提取EXIF数据
        guard let imageSource = CGImageSourceCreateWithData(imageData as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [String: Any] else {
            // 如果没有EXIF数据，返回基本信息
            return CompleteMetadata(
                fileSize: fileSize,
                creationDate: creationDateString,
                pixelWidth: nil,
                pixelHeight: nil,
                orientation: nil,
                dateTimeOriginal: nil,
                dateTimeDigitized: nil,
                gpsLatitude: nil,
                gpsLongitude: nil,
                gpsAltitude: nil,
                make: nil,
                model: nil,
                lensMake: nil,
                lensModel: nil,
                fNumber: nil,
                exposureTime: nil,
                iso: nil,
                focalLength: nil,
                flash: nil,
                colorSpace: nil,
                profileName: nil,
                dpiWidth: nil,
                dpiHeight: nil,
                software: nil,
                exifData: nil
            )
        }
        
        // 图片尺寸
        let pixelWidth = properties[kCGImagePropertyPixelWidth as String] as? Int
        let pixelHeight = properties[kCGImagePropertyPixelHeight as String] as? Int
        let orientation = properties[kCGImagePropertyOrientation as String] as? Int
        
        // DPI
        let dpiWidth = properties[kCGImagePropertyDPIWidth as String] as? Int
        let dpiHeight = properties[kCGImagePropertyDPIHeight as String] as? Int
        
        // 颜色空间
        let colorSpace = properties[kCGImagePropertyColorModel as String] as? String
        let profileName = properties[kCGImagePropertyProfileName as String] as? String
        
        // EXIF字典
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let gps = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any]
        
        // 拍摄时间
        var dateTimeOriginal: String?
        var dateTimeDigitized: String?
        if let exif = exif {
            dateTimeOriginal = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String
            dateTimeDigitized = exif[kCGImagePropertyExifDateTimeDigitized as String] as? String
        }
        
        // GPS位置
        var gpsLatitude: Double?
        var gpsLongitude: Double?
        var gpsAltitude: Double?
        if let gps = gps {
            if let lat = gps[kCGImagePropertyGPSLatitude as String] as? Double,
               let latRef = gps[kCGImagePropertyGPSLatitudeRef as String] as? String {
                gpsLatitude = latRef == "N" ? lat : -lat
            }
            if let lon = gps[kCGImagePropertyGPSLongitude as String] as? Double,
               let lonRef = gps[kCGImagePropertyGPSLongitudeRef as String] as? String {
                gpsLongitude = lonRef == "E" ? lon : -lon
            }
            gpsAltitude = gps[kCGImagePropertyGPSAltitude as String] as? Double
        }
        
        // 相机信息
        var make: String?
        var model: String?
        var lensMake: String?
        var lensModel: String?
        var software: String?
        
        if let tiff = tiff {
            make = tiff[kCGImagePropertyTIFFMake as String] as? String
            model = tiff[kCGImagePropertyTIFFModel as String] as? String
            software = tiff[kCGImagePropertyTIFFSoftware as String] as? String
        }
        
        if let exif = exif {
            lensMake = exif[kCGImagePropertyExifLensMake as String] as? String
            lensModel = exif[kCGImagePropertyExifLensModel as String] as? String
        }
        
        // 拍摄参数
        var fNumber: Double?
        var exposureTime: String?
        var iso: Int?
        var focalLength: Double?
        var flash: String?
        
        if let exif = exif {
            fNumber = exif[kCGImagePropertyExifFNumber as String] as? Double
            
            if let expTime = exif[kCGImagePropertyExifExposureTime as String] as? Double {
                if expTime < 1 {
                    exposureTime = "1/\(Int(1/expTime))"
                } else {
                    exposureTime = "\(expTime)s"
                }
            }
            
            if let isoArray = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [Int], let firstISO = isoArray.first {
                iso = firstISO
            }
            
            focalLength = exif[kCGImagePropertyExifFocalLength as String] as? Double
            
            if let flashValue = exif[kCGImagePropertyExifFlash as String] as? Int {
                flash = flashValue == 0 ? "No Flash" : "Flash"
            }
        }
        
        // 转换完整EXIF为可序列化的字典
        var exifDict: [String: String] = [:]
        
        func addToDict(_ dict: [String: Any], prefix: String = "") {
            for (key, value) in dict {
                let fullKey = prefix.isEmpty ? key : "\(prefix).\(key)"
                if let stringValue = value as? String {
                    exifDict[fullKey] = stringValue
                } else if let numberValue = value as? NSNumber {
                    exifDict[fullKey] = numberValue.description
                } else if let arrayValue = value as? [Any] {
                    exifDict[fullKey] = "\(arrayValue)"
                }
            }
        }
        
        if let exif = exif {
            addToDict(exif, prefix: "EXIF")
        }
        if let tiff = tiff {
            addToDict(tiff, prefix: "TIFF")
        }
        if let gps = gps {
            addToDict(gps, prefix: "GPS")
        }
        
        return CompleteMetadata(
            fileSize: fileSize,
            creationDate: creationDateString,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            orientation: orientation,
            dateTimeOriginal: dateTimeOriginal,
            dateTimeDigitized: dateTimeDigitized,
            gpsLatitude: gpsLatitude,
            gpsLongitude: gpsLongitude,
            gpsAltitude: gpsAltitude,
            make: make,
            model: model,
            lensMake: lensMake,
            lensModel: lensModel,
            fNumber: fNumber,
            exposureTime: exposureTime,
            iso: iso,
            focalLength: focalLength,
            flash: flash,
            colorSpace: colorSpace,
            profileName: profileName,
            dpiWidth: dpiWidth,
            dpiHeight: dpiHeight,
            software: software,
            exifData: exifDict.isEmpty ? nil : exifDict
        )
    }
    
    // 从图片数据中提取EXIF信息
    static func extractEXIFData(from imageData: Data) -> [String: Any]? {
        guard let imageSource = CGImageSourceCreateWithData(imageData as CFData, nil) else {
            print("❌ 无法创建图片源")
            return nil
        }
        
        guard let imageProperties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [String: Any] else {
            print("❌ 无法读取图片属性")
            return nil
        }
        
        return imageProperties
    }
    
    // 提取拍摄时间
    static func extractDateTime(from exifData: [String: Any]) -> String? {
        // 优先从EXIF字典中获取
        if let exif = exifData[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            // DateTimeOriginal: 原始拍摄时间
            if let dateTime = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String {
                return dateTime
            }
            // DateTime: 文件修改时间
            if let dateTime = exif[kCGImagePropertyExifDateTimeDigitized as String] as? String {
                return dateTime
            }
        }
        
        // 从TIFF字典获取
        if let tiff = exifData[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            if let dateTime = tiff[kCGImagePropertyTIFFDateTime as String] as? String {
                return dateTime
            }
        }
        
        return nil
    }
    
    // 提取GPS位置信息
    static func extractGPSInfo(from exifData: [String: Any]) -> (latitude: Double, longitude: Double)? {
        guard let gps = exifData[kCGImagePropertyGPSDictionary as String] as? [String: Any] else {
            return nil
        }
        
        guard let latitude = gps[kCGImagePropertyGPSLatitude as String] as? Double,
              let latitudeRef = gps[kCGImagePropertyGPSLatitudeRef as String] as? String,
              let longitude = gps[kCGImagePropertyGPSLongitude as String] as? Double,
              let longitudeRef = gps[kCGImagePropertyGPSLongitudeRef as String] as? String else {
            return nil
        }
        
        let lat = latitudeRef == "N" ? latitude : -latitude
        let lon = longitudeRef == "E" ? longitude : -longitude
        
        return (lat, lon)
    }
    
    // 提取相机信息
    static func extractCameraInfo(from exifData: [String: Any]) -> (make: String?, model: String?)? {
        guard let tiff = exifData[kCGImagePropertyTIFFDictionary as String] as? [String: Any] else {
            return nil
        }
        
        let make = tiff[kCGImagePropertyTIFFMake as String] as? String
        let model = tiff[kCGImagePropertyTIFFModel as String] as? String
        
        return (make, model)
    }
    
    // 打印EXIF信息（用于调试）
    static func printEXIFInfo(from imageData: Data) {
        guard let exifData = extractEXIFData(from: imageData) else {
            print("⚠️ 图片不包含EXIF数据")
            return
        }
        
        print("📸 EXIF数据信息:")
        
        // 拍摄时间
        if let dateTime = extractDateTime(from: exifData) {
            print("   📅 拍摄时间: \(dateTime)")
        }
        
        // GPS位置
        if let gps = extractGPSInfo(from: exifData) {
            print("   📍 GPS位置: 纬度 \(gps.latitude), 经度 \(gps.longitude)")
        }
        
        // 相机信息
        if let camera = extractCameraInfo(from: exifData) {
            if let make = camera.make {
                print("   📷 相机品牌: \(make)")
            }
            if let model = camera.model {
                print("   📷 相机型号: \(model)")
            }
        }
        
        // 图片尺寸
        if let width = exifData[kCGImagePropertyPixelWidth as String] as? Int,
           let height = exifData[kCGImagePropertyPixelHeight as String] as? Int {
            print("   📐 图片尺寸: \(width) x \(height)")
        }
        
        // 方向
        if let orientation = exifData[kCGImagePropertyOrientation as String] as? Int {
            print("   🔄 方向: \(orientation)")
        }
    }
    
    // 检查数据是否包含EXIF
    static func hasEXIFData(in imageData: Data) -> Bool {
        return extractEXIFData(from: imageData) != nil
    }
}





