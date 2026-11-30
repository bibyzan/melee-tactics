// SPDX-License-Identifier: GPL-3.0-or-later
// The fighters' stock icons, taken from the player's own disc: none of
// Melee's art ships with the app. The twin of icons.mjs.
//
// They are the 24x24 CI4 images of the stock icon texture animation in
// IfAll.dat (Stc_scemdls); image N is the default costume of icon slot N,
// the slot gm_80168B34 gives a character kind.
import UIKit

enum StockIcons {
    /// Character kind to icon, or nil when the disc does not have them where
    /// expected (or is a compressed image this cannot read directly).
    static func load(from disc: URL) -> [Int: UIImage]? {
        guard let file = DiscFiles.read(disc, names: ["IfAll.usd", "IfAll.dat"]),
              let data = HSDData(file: file) else { return nil }
        // The texture animation: 130 images and palettes, the first a 24x24 CI4.
        var at = 0
        while at + 0x18 <= data.count {
            defer { at += 4 }
            let images = data.u16(at + 0x14)
            guard images >= 26, images == data.u16(at + 0x16), data.u32(at + 4) <= 8 else { continue }
            let imageTable = data.u32(at + 0xc), tlutTable = data.u32(at + 0x10)
            guard data.isPointer(imageTable), data.isPointer(tlutTable) else { continue }
            let first = data.u32(imageTable)
            guard data.isPointer(first), data.imageShape(first) == (24, 24, 8) else { continue }
            var icons: [Int: UIImage] = [:]
            for kind in 0..<26 {
                let slot = iconSlot(kind)
                icons[kind] = data.paletteImage(image: data.u32(imageTable + slot * 4),
                                                tlut: data.u32(tlutTable + slot * 4))
            }
            return icons
        }
        return nil
    }

    // The icon slot for a character kind (gm_80168B34): Zelda and Sheik are
    // split by the fighter, and every kind after Sheik is one down.
    private static func iconSlot(_ kind: Int) -> Int {
        let sheik = 19
        return kind == sheik ? 25 : kind > sheik ? kind - 1 : kind
    }
}
