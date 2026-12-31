import Foundation
import zlib

func gzip(_ data: Data) throws -> Data {
  var file = try Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0xFF]) + ((data as NSData).compressed(using: .zlib) as Data)
  let checksum = data.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
  for number in [UInt32(checksum), UInt32(data.count)] {
    withUnsafeBytes(of: number.littleEndian) { file.append(contentsOf: $0) }
  }
  return file
}
