.pragma library

// Minimal QR Code encoder (byte mode, error-correction level M, versions
// 1-10 -- up to 213 bytes, plenty for a WIFI:... share string). Follows the
// structure of Project Nayuki's reference implementation (MIT). There's no
// qrencode / python QR module on this machine, so the Wi-Fi panel's "Share"
// view draws the matrix this returns onto a Canvas instead.
//
// encode(text) -> array of rows, each an array of booleans (true = dark),
// or null if the text doesn't fit in version 10.

var ECC_PER_BLOCK = [-1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26]
var NUM_BLOCKS    = [-1,  1,  1,  1,  2,  2,  4,  4,  4,  5,  5]

function utf8Bytes(str) {
    var out = []
    var s = unescape(encodeURIComponent(str))
    for (var i = 0; i < s.length; i++) out.push(s.charCodeAt(i))
    return out
}

function numRawDataModules(ver) {
    var result = (16 * ver + 128) * ver + 64
    if (ver >= 2) {
        var numAlign = Math.floor(ver / 7) + 2
        result -= (25 * numAlign - 10) * numAlign - 55
        if (ver >= 7) result -= 36
    }
    return result
}

function numDataCodewords(ver) {
    return Math.floor(numRawDataModules(ver) / 8) - ECC_PER_BLOCK[ver] * NUM_BLOCKS[ver]
}

function gfMul(x, y) {
    var z = 0
    for (var i = 7; i >= 0; i--) {
        z = (z << 1) ^ ((z >>> 7) * 0x11D)
        z ^= ((y >>> i) & 1) * x
    }
    return z & 0xFF
}

function rsDivisor(degree) {
    var result = []
    for (var i = 0; i < degree - 1; i++) result.push(0)
    result.push(1)
    var root = 1
    for (i = 0; i < degree; i++) {
        for (var j = 0; j < result.length; j++) {
            result[j] = gfMul(result[j], root)
            if (j + 1 < result.length) result[j] ^= result[j + 1]
        }
        root = gfMul(root, 0x02)
    }
    return result
}

function rsRemainder(data, divisor) {
    var result = divisor.map(function () { return 0 })
    for (var i = 0; i < data.length; i++) {
        var factor = data[i] ^ result.shift()
        result.push(0)
        for (var j = 0; j < divisor.length; j++) result[j] ^= gfMul(divisor[j], factor)
    }
    return result
}

function addEccAndInterleave(data, ver) {
    var numBlocks = NUM_BLOCKS[ver]
    var blockEccLen = ECC_PER_BLOCK[ver]
    var rawCodewords = Math.floor(numRawDataModules(ver) / 8)
    var numShortBlocks = numBlocks - rawCodewords % numBlocks
    var shortBlockLen = Math.floor(rawCodewords / numBlocks)
    var divisor = rsDivisor(blockEccLen)
    var blocks = []
    for (var i = 0, k = 0; i < numBlocks; i++) {
        var len = shortBlockLen - blockEccLen + (i < numShortBlocks ? 0 : 1)
        var dat = data.slice(k, k + len)
        k += len
        var ecc = rsRemainder(dat, divisor)
        if (i < numShortBlocks) dat.push(0)
        blocks.push(dat.concat(ecc))
    }
    var result = []
    for (i = 0; i < blocks[0].length; i++) {
        for (var j = 0; j < blocks.length; j++) {
            if (i !== shortBlockLen - blockEccLen || j >= numShortBlocks) result.push(blocks[j][i])
        }
    }
    return result
}

function alignmentPositions(ver, size) {
    if (ver === 1) return []
    var numAlign = Math.floor(ver / 7) + 2
    var step = Math.ceil((ver * 4 + 4) / (numAlign * 2 - 2)) * 2
    var result = [6]
    for (var pos = size - 7; result.length < numAlign; pos -= step) result.splice(1, 0, pos)
    return result
}

function maskBit(mask, x, y) {
    switch (mask) {
    case 0: return (x + y) % 2 === 0
    case 1: return y % 2 === 0
    case 2: return x % 3 === 0
    case 3: return (x + y) % 3 === 0
    case 4: return (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0
    case 5: return x * y % 2 + x * y % 3 === 0
    case 6: return (x * y % 2 + x * y % 3) % 2 === 0
    default: return ((x + y) % 2 + x * y % 3) % 2 === 0
    }
}

function encode(text) {
    var bytes = utf8Bytes(text)

    var ver = 1
    for (; ver <= 10; ver++) {
        var ccBits = ver < 10 ? 8 : 16
        if (4 + ccBits + bytes.length * 8 <= numDataCodewords(ver) * 8) break
    }
    if (ver > 10) return null

    // Bit stream: byte mode indicator, count, payload, terminator, padding.
    var bits = []
    function appendBits(val, len) {
        for (var i = len - 1; i >= 0; i--) bits.push((val >>> i) & 1)
    }
    appendBits(0x4, 4)
    appendBits(bytes.length, ver < 10 ? 8 : 16)
    for (var i = 0; i < bytes.length; i++) appendBits(bytes[i], 8)
    var capacityBits = numDataCodewords(ver) * 8
    appendBits(0, Math.min(4, capacityBits - bits.length))
    appendBits(0, (8 - bits.length % 8) % 8)
    for (var pad = 0xEC; bits.length < capacityBits; pad ^= 0xEC ^ 0x11) appendBits(pad, 8)

    var dataCodewords = []
    for (i = 0; i < bits.length; i += 8) {
        var b = 0
        for (var j = 0; j < 8; j++) b = (b << 1) | bits[i + j]
        dataCodewords.push(b)
    }
    var allCodewords = addEccAndInterleave(dataCodewords, ver)

    var size = ver * 4 + 17
    var modules = [], isFunc = []
    for (var y = 0; y < size; y++) {
        modules.push([]); isFunc.push([])
        for (var x = 0; x < size; x++) { modules[y].push(false); isFunc[y].push(false) }
    }
    function setFunc(x, y, dark) { modules[y][x] = dark; isFunc[y][x] = true }

    // Timing patterns
    for (i = 0; i < size; i++) {
        setFunc(6, i, i % 2 === 0)
        setFunc(i, 6, i % 2 === 0)
    }
    // Finder patterns (+ separators)
    var finders = [[3, 3], [size - 4, 3], [3, size - 4]]
    for (var f = 0; f < 3; f++) {
        for (var dy = -4; dy <= 4; dy++) {
            for (var dx = -4; dx <= 4; dx++) {
                var xx = finders[f][0] + dx, yy = finders[f][1] + dy
                if (xx < 0 || xx >= size || yy < 0 || yy >= size) continue
                var dist = Math.max(Math.abs(dx), Math.abs(dy))
                setFunc(xx, yy, dist !== 2 && dist !== 4)
            }
        }
    }
    // Alignment patterns
    var align = alignmentPositions(ver, size)
    var n = align.length
    for (i = 0; i < n; i++) {
        for (j = 0; j < n; j++) {
            if ((i === 0 && j === 0) || (i === 0 && j === n - 1) || (i === n - 1 && j === 0)) continue
            for (dy = -2; dy <= 2; dy++)
                for (dx = -2; dx <= 2; dx++)
                    setFunc(align[i] + dx, align[j] + dy, Math.max(Math.abs(dx), Math.abs(dy)) !== 1)
        }
    }

    function drawFormatBits(mask) {
        var data = (0 << 3) | mask // level M = 0b00
        var rem = data
        for (var i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >>> 9) * 0x537)
        var fbits = ((data << 10) | rem) ^ 0x5412
        function bit(i) { return ((fbits >>> i) & 1) !== 0 }
        for (i = 0; i <= 5; i++) setFunc(8, i, bit(i))
        setFunc(8, 7, bit(6))
        setFunc(8, 8, bit(7))
        setFunc(7, 8, bit(8))
        for (i = 9; i < 15; i++) setFunc(14 - i, 8, bit(i))
        for (i = 0; i < 8; i++) setFunc(size - 1 - i, 8, bit(i))
        for (i = 8; i < 15; i++) setFunc(8, size - 15 + i, bit(i))
        setFunc(8, size - 8, true)
    }
    drawFormatBits(0) // reserve the area; redrawn once the mask is chosen

    if (ver >= 7) {
        var rem = ver
        for (i = 0; i < 12; i++) rem = (rem << 1) ^ ((rem >>> 11) * 0x1F25)
        var vbits = (ver << 12) | rem
        for (i = 0; i < 18; i++) {
            var vb = ((vbits >>> i) & 1) !== 0
            var a = size - 11 + i % 3, c = Math.floor(i / 3)
            setFunc(a, c, vb)
            setFunc(c, a, vb)
        }
    }

    // Data, zig-zagging up/down in 2-module columns from the right edge.
    var bitIndex = 0
    for (var right = size - 1; right >= 1; right -= 2) {
        if (right === 6) right = 5
        for (var vert = 0; vert < size; vert++) {
            for (j = 0; j < 2; j++) {
                x = right - j
                var upward = ((right + 1) & 2) === 0
                y = upward ? size - 1 - vert : vert
                if (!isFunc[y][x] && bitIndex < allCodewords.length * 8) {
                    modules[y][x] = ((allCodewords[bitIndex >>> 3] >>> (7 - (bitIndex & 7))) & 1) !== 0
                    bitIndex++
                }
            }
        }
    }

    function applyMask(mask) {
        for (var y = 0; y < size; y++)
            for (var x = 0; x < size; x++)
                if (!isFunc[y][x] && maskBit(mask, x, y)) modules[y][x] = !modules[y][x]
    }

    function penalty() {
        var score = 0, dark = 0
        function lineScore(get) {
            var s = 0
            for (var a = 0; a < size; a++) {
                var run = 1
                for (var b = 1; b <= size; b++) {
                    if (b < size && get(a, b) === get(a, b - 1)) { run++; continue }
                    if (run >= 5) s += 3 + run - 5
                    run = 1
                }
                // 1:1:3:1:1 finder-like pattern with 4 light modules on either side
                for (b = 0; b + 11 <= size; b++) {
                    var p = ""
                    for (var k = 0; k < 11; k++) p += get(a, b + k) ? "1" : "0"
                    if (p === "10111010000" || p === "00001011101") s += 40
                }
            }
            return s
        }
        score += lineScore(function (r, c) { return modules[r][c] })
        score += lineScore(function (c, r) { return modules[r][c] })
        for (var y = 0; y < size; y++) {
            for (var x = 0; x < size; x++) {
                if (modules[y][x]) dark++
                if (y + 1 < size && x + 1 < size) {
                    var col = modules[y][x]
                    if (col === modules[y][x + 1] && col === modules[y + 1][x] && col === modules[y + 1][x + 1]) score += 3
                }
            }
        }
        var total = size * size
        score += Math.max(0, Math.ceil(Math.abs(dark * 20 - total * 10) / total) - 1) * 10
        return score
    }

    var bestMask = 0, bestScore = Infinity
    for (var m = 0; m < 8; m++) {
        applyMask(m)
        drawFormatBits(m)
        var s = penalty()
        if (s < bestScore) { bestScore = s; bestMask = m }
        applyMask(m) // XOR again to undo
    }
    applyMask(bestMask)
    drawFormatBits(bestMask)
    return modules
}

// Escapes \ ; , : " per the de-facto WIFI: QR payload format.
function wifiPayload(ssid, password, security) {
    function esc(s) { return String(s).replace(/([\\;,:"])/g, "\\$1") }
    var t = security === "nopass" ? "nopass" : (security || "WPA")
    return "WIFI:T:" + t + ";S:" + esc(ssid) + ";" + (t === "nopass" ? "" : "P:" + esc(password) + ";") + ";"
}
