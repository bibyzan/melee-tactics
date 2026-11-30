// SPDX-License-Identifier: GPL-3.0-or-later
// Reading Melee's own art off the player's disc, for the menus the app draws
// itself (StockIcons.swift, SelectScreenArt.swift): files from the disc's
// root directory, the data section of an HSD archive, and GameCube palette
// images (CI4, CI8) decoded to UIImages. Nothing from the disc ships with
// the app.
import UIKit

/// The data section of an HSD archive (a .dat/.usd file), read big-endian.
struct HSDData {
    let bytes: Data

    init?(file: Data) {
        guard file.count > 0x20 else { return nil }
        let size = Int(Self.u32(file, 4))
        guard size > 0, 0x20 + size <= file.count else { return nil }
        bytes = file.subdata(in: 0x20..<(0x20 + size))
    }

    var count: Int { bytes.count }

    func u16(_ o: Int) -> Int {
        guard o >= 0, o + 2 <= bytes.count else { return 0 }
        return Int(bytes[bytes.startIndex + o]) << 8 | Int(bytes[bytes.startIndex + o + 1])
    }

    func u32(_ o: Int) -> Int { Int(Self.u32(bytes, o)) }

    /// A pointer inside the data section.
    func isPointer(_ p: Int) -> Bool { p > 0 && p < bytes.count && p % 4 == 0 }

    func byte(_ o: Int) -> UInt8 { bytes[bytes.startIndex + o] }

    static func u32(_ b: Data, _ o: Int) -> UInt32 {
        guard o >= 0, o + 4 <= b.count else { return 0 }
        let s = b.startIndex + o
        return UInt32(b[s]) << 24 | UInt32(b[s + 1]) << 16 | UInt32(b[s + 2]) << 8 | UInt32(b[s + 3])
    }

    // ---- GX images ------------------------------------------------------

    /// An image descriptor's size and format (HSD_ImageDesc: data, width,
    /// height, format).
    func imageShape(_ desc: Int) -> (width: Int, height: Int, format: Int) {
        (u16(desc + 4), u16(desc + 6), u32(desc + 8))
    }

    /// A palette (CI4 or CI8) image from its image and palette descriptors.
    func paletteImage(image desc: Int, tlut: Int) -> UIImage? {
        let (w, h, format) = imageShape(desc)
        let pixels = u32(desc), lut = u32(tlut), lutFormat = u32(tlut + 4)
        let ci8 = format == 9
        guard format == 8 || ci8, w > 0, h > 0, w % 8 == 0, h % (ci8 ? 4 : 8) == 0,
              pixels + (ci8 ? w * h : w * h / 2) <= count, isPointer(lut) else { return nil }
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        func put(_ x: Int, _ y: Int, _ index: Int) {
            let (r, g, b, a) = Self.colour(u16(lut + index * 2), format: lutFormat)
            let at = (y * w + x) * 4
            // Premultiplied, as CoreGraphics wants it.
            rgba[at] = UInt8(Int(r) * Int(a) / 255)
            rgba[at + 1] = UInt8(Int(g) * Int(a) / 255)
            rgba[at + 2] = UInt8(Int(b) * Int(a) / 255)
            rgba[at + 3] = a
        }
        if ci8 {
            // 8x4 tiles, a byte a pixel.
            for ty in 0..<(h / 4) {
                for tx in 0..<(w / 8) {
                    let tile = pixels + (ty * (w / 8) + tx) * 32
                    for p in 0..<32 { put(tx * 8 + p % 8, ty * 4 + p / 8, Int(byte(tile + p))) }
                }
            }
        } else {
            // 8x8 tiles, two pixels a byte.
            for ty in 0..<(h / 8) {
                for tx in 0..<(w / 8) {
                    let tile = pixels + (ty * (w / 8) + tx) * 32
                    for p in 0..<64 {
                        let b = Int(byte(tile + (p >> 1)))
                        put(tx * 8 + (p & 7), ty * 8 + (p >> 3), p & 1 != 0 ? b & 15 : b >> 4)
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: image)
    }

    // A GX palette entry as RGBA.
    private static func colour(_ v: Int, format: Int) -> (UInt8, UInt8, UInt8, UInt8) {
        func c(_ x: Int, _ max: Int) -> UInt8 { UInt8(x * 255 / max) }
        switch format {
        case 2: // RGB5A3
            if v & 0x8000 != 0 { return (c((v >> 10) & 31, 31), c((v >> 5) & 31, 31), c(v & 31, 31), 255) }
            return (UInt8(((v >> 8) & 15) * 17), UInt8(((v >> 4) & 15) * 17), UInt8((v & 15) * 17), c((v >> 12) & 7, 7))
        case 1: // RGB565
            return (c(v >> 11, 31), c((v >> 5) & 63, 63), c(v & 31, 31), 255)
        default: // IA8
            return (UInt8(v & 255), UInt8(v & 255), UInt8(v & 255), UInt8(v >> 8))
        }
    }
}

enum DiscFiles {
    /// A file in the disc's root directory, by name (the first that exists),
    /// from a plain image; nil for a compressed one, which needs nod.
    static func read(_ disc: URL, names: [String]) -> Data? {
        guard ["iso", "gcm"].contains(disc.pathExtension.lowercased()),
              let file = try? FileHandle(forReadingFrom: disc) else { return nil }
        defer { try? file.close() }
        func read(_ offset: UInt32, _ length: UInt32) -> Data? {
            try? file.seek(toOffset: UInt64(offset))
            return try? file.read(upToCount: Int(length))
        }
        guard let header = read(0x424, 8) else { return nil }
        let fstAt = HSDData.u32(header, 0), fstSize = HSDData.u32(header, 4)
        guard let fst = read(fstAt, fstSize), fst.count >= 12 else { return nil }
        let count = Int(HSDData.u32(fst, 8))
        let strings = count * 12
        guard count > 1, strings <= fst.count else { return nil }
        for want in names {
            for i in 1..<count {
                let e = i * 12
                guard fst[e] == 0 else { continue } // a directory
                var at = strings + Int(HSDData.u32(fst, e) & 0xffffff)
                var name = ""
                while at < fst.count, fst[at] != 0 {
                    name.append(Character(UnicodeScalar(fst[at])))
                    at += 1
                }
                if name == want { return read(HSDData.u32(fst, e + 4), HSDData.u32(fst, e + 8)) }
            }
        }
        return nil
    }
}
