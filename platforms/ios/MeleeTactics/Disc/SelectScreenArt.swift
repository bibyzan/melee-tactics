// SPDX-License-Identifier: GPL-3.0-or-later
// Melee's character select screen art, from the player's disc (MnSlChr.usd),
// for the app's own fighter picker:
//
// - the grid icons, each fighter's face with its name plate (64x56 CI8): the
//   first 25 such textures in the file, one per fighter in the order below.
//   Sheik has none (Melee reaches Sheik through Zelda).
// - the portraits shown in each player's slot (136x188 CI8): a texture
//   animation of 118, costume by costume, the first 25 every fighter's default
//   in character-kind order with Sheik left out.
//
// Either set is nil when the disc does not have it where expected; the
// picker then uses the stock icons.
import UIKit

struct SelectScreenArt {
    var icons: [Int: UIImage] = [:]
    var portraits: [Int: UIImage] = [:]

    /// The grid icons' order in MnSlChr, by character kind.
    private static let iconOrder = [8, 7, 5, 12, 17, 1, 0, 2, 11, 14, 4, 16, 18, 6, 13, 15, 10, 3, 9, 23, 24, 21, 20, 25, 22]
    private static let sheik = 19

    static func load(from disc: URL) -> SelectScreenArt? {
        guard let file = DiscFiles.read(disc, names: ["MnSlChr.usd", "MnSlChr.dat"]),
              let data = HSDData(file: file) else { return nil }
        var art = SelectScreenArt()
        art.icons = icons(data) ?? [:]
        art.portraits = portraits(data) ?? [:]
        return art.icons.isEmpty && art.portraits.isEmpty ? nil : art
    }

    // Texture objects (HSD_TObjDesc) carry their image and palette
    // descriptors at 0x4C and 0x50; the grid icons are the 64x56 CI8 ones.
    private static func icons(_ data: HSDData) -> [Int: UIImage]? {
        var seen = Set<Int>()
        var found: [UIImage] = []
        var at = 0
        while at + 0x58 <= data.count, found.count < iconOrder.count {
            defer { at += 4 }
            let desc = data.u32(at + 0x4c), tlut = data.u32(at + 0x50)
            guard data.isPointer(desc), data.isPointer(tlut), data.imageShape(desc) == (64, 56, 9),
                  data.u32(tlut + 4) <= 2, seen.insert(data.u32(desc)).inserted,
                  let image = data.paletteImage(image: desc, tlut: tlut) else { continue }
            found.append(image)
        }
        guard found.count == iconOrder.count else { return nil }
        return Dictionary(uniqueKeysWithValues: zip(iconOrder, found))
    }

    // The portrait texture animation (HSD_TexAnim: image and palette tables
    // at 0xC and 0x10, their lengths at 0x14 and 0x16).
    private static func portraits(_ data: HSDData) -> [Int: UIImage]? {
        var at = 0
        while at + 0x18 <= data.count {
            defer { at += 4 }
            let images = data.u16(at + 0x14)
            guard images >= 25, images == data.u16(at + 0x16), data.u32(at + 4) <= 32 else { continue }
            let imageTable = data.u32(at + 0xc), tlutTable = data.u32(at + 0x10)
            guard data.isPointer(imageTable), data.isPointer(tlutTable) else { continue }
            let first = data.u32(imageTable)
            guard data.isPointer(first), data.imageShape(first) == (136, 188, 9) else { continue }
            var portraits: [Int: UIImage] = [:]
            for kind in 0..<26 where kind != sheik {
                let index = kind > sheik ? kind - 1 : kind
                portraits[kind] = data.paletteImage(image: data.u32(imageTable + index * 4),
                                                    tlut: data.u32(tlutTable + index * 4))
            }
            return portraits
        }
        return nil
    }
}
