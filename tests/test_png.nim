import pixie, pixie/fileformats/png, pngsuite, strformat
import crunchy, zippy

when defined(writeImages):
  import write_images

when defined(writeImages):
  resetOutputDir(pngSuiteOutputDir)
  echo &"Writing decoded PNGSuite images to {pngSuiteOutputDir}"

for file in pngSuiteFiles:
  let
    original = readFile(&"tests/fileformats/png/pngsuite/{file}.png")
    decoded = decodePng(original)
    encoded = encodePng(decoded)
  when defined(writeImages):
    newImage(decoded).writeOutputImage(pngSuiteOutputDir, file)

block:
  let
    png8 = decodePng(readFile("tests/fileformats/png/pngsuite/basn2c08.png"))
    png16 = decodePng(readFile("tests/fileformats/png/pngsuite/basn2c16.png"))
    image16 = png16.convertToImage()
  doAssert png8.bitDepth == 8
  doAssert png8.data.len == png8.width * png8.height
  doAssert png8.data16.len == 0
  doAssert png16.bitDepth == 16
  doAssert png16.data.len == 0
  doAssert png16.data16.len == png16.width * png16.height
  doAssert image16.width == png16.width
  doAssert image16.height == png16.height

block:
  for channels in 1 .. 4:
    var data: seq[uint8]
    for x in 0 ..< 16:
      for y in 0 ..< 16:
        var components = newSeq[uint8](channels)
        for i in 0 ..< channels:
          components[i] = (x * 16).uint8
        data.add(components)
    let encoded = encodePng(16, 16, channels, data[0].addr, data.len)

  for file in pngSuiteCorruptedFiles:
    try:
      discard decodePng(readFile(&"tests/fileformats/png/pngsuite/{file}.png"))
      doAssert false
    except PixieError:
      discard

block:
  discard readImage("tests/fileformats/png/trailing_data.png")

block:
  let dimensions =
    decodeImageDimensions(readFile("tests/fileformats/png/mandrill.png"))
  doAssert dimensions.width == 512
  doAssert dimensions.height == 512

block filteredPixels:
  # Exercise predictor ties, wrapping additions, narrow rows, and transitions
  # between filters. Four bytes per pixel also includes 16-bit gray-alpha.
  proc addBigEndian(data: var string, value: uint32) =
    for shift in countdown(24, 0, 8):
      data.add char((value shr shift) and 255)

  proc addChunk(data: var string, kind, payload: string) =
    data.addBigEndian(payload.len.uint32)
    let start = data.len
    data.add kind
    data.add payload
    data.addBigEndian(crc32(data[start].addr, data.len - start))

  proc paeth(left, up, upperLeft: int): int =
    let
      estimate = left + up - upperLeft
      dl = abs(estimate - left)
      du = abs(estimate - up)
      dc = abs(estimate - upperLeft)
    if dl <= du and dl <= dc: left
    elif du <= dc: up
    else: upperLeft

  for width in [1, 2, 3, 4, 7, 16, 33, 65]:
    for gray16 in [false, true]:
      const Height = 19
      let rowBytes = width * 4
      var raw = newSeq[uint8](rowBytes * Height)
      var state = 12345'u32
      for i in 0 ..< raw.len:
        state = state * 1664525'u32 + 1013904223'u32
        raw[i] = (state shr 24).uint8
      # Equal and extreme neighbors complement the pseudorandom rows.
      for y in [1, 2, 7, 8]:
        for x in 0 ..< rowBytes:
          raw[y * rowBytes + x] = (if y mod 2 == 0: 255'u8 else: 0'u8)
      var filtered: string
      for y in 0 ..< Height:
        let filter = if y < 10: 4 else: (y - 10) mod 5
        filtered.add char(filter)
        for x in 0 ..< rowBytes:
          let
            i = y * rowBytes + x
            left = if x >= 4: raw[i - 4].int else: 0
            up = if y > 0: raw[i - rowBytes].int else: 0
            upperLeft = if y > 0 and x >= 4: raw[i - rowBytes - 4].int else: 0
            predictor = case filter
              of 0: 0
              of 1: left
              of 2: up
              of 3: (left + up) div 2
              else: paeth(left, up, upperLeft)
          filtered.add char((raw[i].int - predictor) and 255)
      var header: string
      header.addBigEndian(width.uint32)
      header.addBigEndian(Height.uint32)
      header.add char(if gray16: 16 else: 8)
      header.add char(if gray16: 4 else: 6)
      header.add "\0\0\0"
      var encoded = "\x89PNG\r\n\x1a\n"
      encoded.addChunk("IHDR", header)
      encoded.addChunk("IDAT", compress(filtered, dataFormat = dfZlib))
      encoded.addChunk("IEND", "")
      let decoded = decodePng(encoded)
      doAssert decoded.width == width and decoded.height == Height
      for i in 0 ..< width * Height:
        if gray16:
          let
            gray = (raw[i * 4].uint16 shl 8) or raw[i * 4 + 1].uint16
            alpha = (raw[i * 4 + 2].uint16 shl 8) or raw[i * 4 + 3].uint16
            pixel = decoded.data16[i]
          doAssert pixel.r == gray and pixel.g == gray and pixel.b == gray
          doAssert pixel.a == alpha
        else:
          doAssert decoded.data[i] == rgba(raw[i * 4], raw[i * 4 + 1],
            raw[i * 4 + 2], raw[i * 4 + 3])
