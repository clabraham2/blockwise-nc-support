/**
  Copyright (C) 2012-2024 by Autodesk, Inc.
  All rights reserved.

  MDES post processor configuration.

  $Revision: 44136 718e4490e477eceb652eadc2d1139c8ffd911475 $
  $Date: 2024-07-29 11:16:35 $

  FORKID {1C86B7F4-7D65-47d7-A19B-CA96ADD758EB}

  Modified by PPD LLC to write MDES 3.2.0. Each change is described in mdes-defects.md beside this file.
*/

description = "MDES Export";
vendor = "Autodesk";
vendorUrl = "http://www.autodesk.com";
legal = "Copyright (C) 2012-2024 by Autodesk, Inc.";
certificationLevel = 2;
minimumRevision = 50131;
capabilities = CAPABILITY_INTERMEDIATE | CAPABILITY_CASCADING | CAPABILITY_MILLING;
extension = "mdes";

longDescription = "Post processor for exporting data in the MDES format";

// user-defined properties
properties = {
};

var xyzFormat = createFormat({decimals:(unit == MM ? 3 : 4)});
// The points of a cutter's outline. A reader takes the cutting diameter as twice a radius of the outline, so a
// radius needs a decimal more than a diameter written as a parameter (mdesLengthFormat) to give the same diameter.
var outlineFormat = createFormat({decimals:(unit == MM ? 5 : 6)});
var spatialFormat = createFormat({decimals:4});
var mdesLengthFormat = createFormat({decimals:4}); // lengths written with a unit, in the posting unit (see onOpen)
var mdesAngleFormat = createFormat({decimals:6}); // angles written with a unit, in degrees

this.exportStock = true;
this.exportPart = true;
this.exportFixture = true;

var destPath = FileSystem.getFolderPath(getCascadingPath());
var projectPath;
var xmlObject = {};
var outputAsJSON = false;
var jobSetupVersion = "3.2.0";
var lengthUnit = "millimetre"; // length_unit of every geometry, the posting unit
var lengthSuffix = "mm"; // unit after every length value, the posting unit
// The color of each body, "red,green,blue,alpha": the colors Blockwise NC's backplot shows these bodies in on
// VS Code's default dark theme, so a file looks the same there with or without the file's colors.
var mdesColors = {
  stock      : "209,134,22,77", // orange; alpha 77 of 255 is 30%, so the target shows through
  target     : "137,209,133,255", // green, the finished part
  fixture    : "157,157,157,255", // gray
  toolCutting: "204,167,0,255", // gold, a cutter's cutting part; a parametric tool, which has one color
  toolShank  : "204,204,204,255", // light gray, the rest of a cutter
  holder     : "154,154,154,255", // mid gray
  probeTip   : "241,76,76,255", // red, a probe's ball
  probeShaft : "229,229,229,255" // near white, a probe's stem
};
var workOffsets = []; // one entry per setup and work offset, in the order the sections use them
var meshSets = []; // the stock, fixture and part meshes of each setup
var magazineObject;
var containerPath; // the .mdes file written
var containerName; // name of the XML file and of the mesh folder inside the container
var containerFolder; // holds the contents of the container until onTerminate() zips them
var containerFiles = []; // the files in that folder: name, the path inside the container, and path, where the file is
var binaryLoadLimit = 16777216; // BinaryFile.loadBinary() fails on a file of this many bytes or more
var fileRetryTime = 10; // seconds a file operation is tried again while another program holds the file open
var fileRetryInterval = 250; // milliseconds between two tries

function onOpen() {
  // Everything is written in the posting unit: the stock, fixture and part meshes Fusion writes are in it, and so
  // are the tool, holder and section values the post reads.
  lengthUnit = (unit == IN) ? "inch" : "millimetre";
  lengthSuffix = (unit == IN) ? "in" : "mm";
}

var jobDescription = "";
function onParameter(name, value) {
  if (name == "job-description") { // name of the setup, given before its sections
    jobDescription = value;
  }
}

function onSection() {
  if (currentSection.getType() != TYPE_MILLING) {
    error(localize("Unsupported operation type, only milling operations are supported."));
    return;
  }
  var number = currentSection.workOffset > 0 ? currentSection.workOffset : 1; // work offset 0 is posted as the first one
  var setupName = toAsciiString(jobDescription);
  // A setup is known by its name: when the operations go back and forth between setups (tool changes ordered across
  // them), Fusion sends the setup's name again each time it comes back, and the setup keeps its one mounting.
  var key = setupName + "/" + number;
  if (!getWorkOffsetEntry(key)) {
    setupName = setupName != "" ? setupName : getWorkOffsetName(number);
    var model = getModelPose(currentSection.getModelOrigin(), currentSection.getModelPlane()); // model coordinate system in this WCS
    workOffsets.push({
      key      : key,
      number   : number,
      name     : getWorkOffsetName(number),
      setupName: setupName,
      model    : model,
      fcs      : getPose(currentSection.getFCSOrigin(), currentSection.getFCSPlane()), // fixture coordinate system in this WCS
      meshes   : getMeshSet(setupName, model)
    });
  }
  skipRemainingSection();
}

var meshParameters = {stock:"autodeskcam:stock-path", fixture:"autodeskcam:fixture-path", part:"autodeskcam:part-path"};

/**
  Returns the meshes of the current setup. Fusion gives each setup its own stock, fixture and part meshes, in the WCS
  of that setup, as parameters of its sections (sent as fusion360:stock-path and so on). The global parameters hold the
  meshes of the first setup only; they are used, in the first setup's WCS, when a setup has no meshes of its own.
*/
function getMeshSet(setupName, model) {
  var paths = {};
  var own = false;
  var kind;
  for (kind in meshParameters) {
    if (hasParameter(meshParameters[kind])) {
      paths[kind] = getParameter(meshParameters[kind]);
      own = true;
    }
  }
  if (!own) {
    for (kind in meshParameters) {
      if (hasGlobalParameter(meshParameters[kind])) {
        paths[kind] = getGlobalParameter(meshParameters[kind]);
      }
    }
  }
  if (!paths.stock) {
    paths.part = undefined; // the part is written as the target of the stock
  }
  for (var i = 0; i < meshSets.length; ++i) { // the same meshes as an earlier setup, in that setup's WCS
    if (meshSets[i].stock == paths.stock && meshSets[i].fixture == paths.fixture && meshSets[i].part == paths.part) {
      return meshSets[i];
    }
  }
  var meshSet = {stock:paths.stock, fixture:paths.fixture, part:paths.part, setupName:setupName, frame:model};
  meshSets.push(meshSet);
  return meshSet;
}

/** Create the appropraite XML output*/
function onClose() {
  var written = false;
  try {
    createContainerFolder();
    getMeshPaths();
    createJobSetup();
    createLibrary();
    createWorkAreaAssignment();
    if (magazineObject) {
      xmlObject.MDESEquipment.MagazineAssignment = magazineObject;
    }
    closeJobSetup();
    written = true;
  } finally {
    if (!written) {
      removeContainerFolder(0); // an exception: onTerminate() does not run after it
    }
  }
}

/**
  Runs a file operation, again while it fails, for up to the given time in seconds. Returns undefined when it succeeded,
  and the message of its last error when it did not.

  A program that watches the output folder, such as the sync of a cloud drive or a virus scanner, opens each new file
  there for a moment. A file operation that meets it fails, a copy with "sharing violation", and succeeds once that
  program has closed the file. The engine has no function that waits, so the wait is a loop on the clock.
*/
function retryFileOperation(operation, seconds) {
  var end = new Date().getTime() + seconds * 1000;
  while (true) {
    try {
      operation();
      return undefined;
    } catch (e) {
      if (new Date().getTime() >= end) {
        return ((e && e.message) ? e.message : String(e)).replace(/\.$/, "");
      }
    }
    var next = new Date().getTime() + fileRetryInterval;
    while (new Date().getTime() < next) {
      // wait
    }
  }
}

/**
  Stops with an error about a file or folder that could not be written or removed, after removing the contents folder.
  error() ends the post at once: no finally block and no onTerminate() runs after it. The error says another program
  may have the file open, unless that cannot be the cause (notHeld).
*/
function fileError(message, reason, notHeld) {
  removeContainerFolder(0);
  error(
    message + (reason ? " (" + reason + ")" : "") + "." + (notHeld ? "" : " " +
    localize("Another program may have it open, such as the sync of a cloud drive or a virus scanner. Post again, or post to a folder that is not synced."))
  );
}

/**
  Removes the contents folder, trying for up to the given time in seconds, and returns whether it is gone. The engine
  reports no error when it cannot remove a folder, so the folder is looked for afterwards.
*/
function removeContainerFolder(seconds) {
  if (!containerFolder) {
    return true;
  }
  retryFileOperation(function () {
    if (FileSystem.isFolder(containerFolder)) {
      FileSystem.removeFolderRecursive(containerFolder);
    }
    if (FileSystem.isFolder(containerFolder)) {
      throw new Error("the folder is still there");
    }
  }, seconds);
  return !FileSystem.isFolder(containerFolder);
}

/**
  Creates the folder that holds the contents of the container: the XML file, and the mesh folder named as the XML file
  without its extension. It is beside the output file, the one place a post may write to at every security level.

  Run as a cascading post, the post has no output file of its own: getOutputPath() is empty and what it writes with
  write() is not kept. The container then goes beside the output of the post it follows, under that file's name.
*/
function createContainerFolder() {
  var outputPath = getOutputPath();
  var cascaded = !outputPath;
  if (cascaded) {
    outputPath = getCascadingPath(); // the output of the post it follows
  }
  if (!outputPath) {
    error(localize("The path of the output file is not known."));
    return;
  }
  containerPath = FileSystem.replaceExtension(outputPath, extension);
  if (cascaded && containerPath.toLowerCase() == outputPath.toLowerCase()) {
    error(localize("The MDES file would replace the output of the post it follows. Give that post another file extension."));
    return;
  }
  containerName = FileSystem.getFilename(containerPath).replace(/\.[^/.]+$/, "");
  containerFolder = FileSystem.getCombinedPath(FileSystem.getFolderPath(containerPath), containerName + ".mdes-contents");
  if (!removeContainerFolder(fileRetryTime)) { // left by an earlier posting; what stayed in it would go into the container
    var leftFolder = containerFolder;
    containerFolder = undefined; // nothing of this posting is in it
    fileError(subst(localize("Cannot remove the folder '%1' that an earlier posting left"), leftFolder));
    return;
  }
  var meshFolder = FileSystem.getCombinedPath(containerFolder, containerName);
  var reason = retryFileOperation(function () {
    FileSystem.makeFolder(containerFolder);
    FileSystem.makeFolder(meshFolder);
    if (!FileSystem.isFolder(meshFolder)) {
      throw new Error("the folder was not made");
    }
  }, fileRetryTime);
  if (reason) {
    fileError(subst(localize("Cannot make the folder '%1'"), meshFolder), reason);
  }
}

/**
  Writes the container: a zip file with the XML file and the mesh folder at its top level. The output file is still
  open while onClose() runs, so the zip can only replace it here.

  On Windows the engine zips the contents folder. On macOS ZipFile.zipTo() is reported not to write the container, so
  the post writes the zip file itself, or has the zip program of macOS write it when a file is too large to load.
*/
function onTerminate() {
  if (!containerFolder) {
    return;
  }
  var reason;
  var large = false; // on macOS, a file is too large to load
  if (!outputAsJSON) {
    if (getPlatform() == "WIN32") {
      reason = retryFileOperation(function () {
        ZipFile.zipTo(containerFolder, containerPath);
      }, fileRetryTime);
    } else {
      for (var i = 0; i < containerFiles.length; ++i) {
        large = large || FileSystem.getFileSize(containerFiles[i].path) >= binaryLoadLimit;
      }
      reason = large ? runZipProgram() : retryFileOperation(writeContainer, fileRetryTime);
    }
  }
  if (reason) {
    try {
      FileSystem.remove(containerPath); // a failed zip can leave a part of the container
    } catch (e) {
      // it is not there, or it is an older file another program holds open
    }
    fileError(subst(localize("Cannot write the MDES file '%1'"), containerPath), reason, large);
    return;
  }
  if (!removeContainerFolder(fileRetryTime)) {
    warning(subst(localize("The MDES file is written. The folder '%1' could not be removed: another program may have a file in it open. Delete it yourself."), containerFolder));
  }
}

/**
  Writes the container from the files of the contents folder, without ZipFile: a zip file whose entries are stored,
  not compressed. The engine lists no folder, so the files are those the post noted as it wrote them. Each file has
  to be smaller than 16 MiB: the engine loads no larger one, and gives no other way to read a file.
*/
function writeContainer() {
  var now = new Date();
  var stamp = toLittleEndian((now.getHours() << 11) | (now.getMinutes() << 5) | (now.getSeconds() >> 1), 2) +
    toLittleEndian(((now.getFullYear() - 1980) << 9) | ((now.getMonth() + 1) << 5) | now.getDate(), 2);
  var parts = []; // the container, in order
  var directory = []; // the central directory, which follows the files
  var offset = 0;
  var directorySize = 0;
  for (var i = 0; i < containerFiles.length; ++i) {
    var data = BinaryFile.loadBinary(containerFiles[i].path); // one character per byte
    var name = toUtf8(containerFiles[i].name);
    var fields = toLittleEndian(20, 2) + // version needed to read the entry, 2.0
      toLittleEndian(name.length != containerFiles[i].name.length ? 0x0800 : 0, 2) + // the name is UTF-8
      toLittleEndian(0, 2) + // stored
      stamp +
      toLittleEndian(getCrc32(data), 4) +
      toLittleEndian(data.length, 4) + // size in the container
      toLittleEndian(data.length, 4) + // size of the file
      toLittleEndian(name.length, 2) +
      toLittleEndian(0, 2); // no extra field
    var header = "PK\x03\x04" + fields + name;
    var entry = "PK\x01\x02" + toLittleEndian(20, 2) + fields +
      toLittleEndian(0, 2) + // no comment
      toLittleEndian(0, 2) + // first disk
      toLittleEndian(0, 2) + toLittleEndian(0, 4) + // no attributes
      toLittleEndian(offset, 4) + name;
    parts.push(header, data);
    directory.push(entry);
    offset += header.length + data.length;
    directorySize += entry.length;
  }
  if (offset + directorySize > 0xffffffff) {
    throw new Error("the files are larger than a zip file can hold");
  }
  var end = "PK\x05\x06" + toLittleEndian(0, 2) + toLittleEndian(0, 2) +
    toLittleEndian(directory.length, 2) + toLittleEndian(directory.length, 2) +
    toLittleEndian(directorySize, 4) + toLittleEndian(offset, 4) +
    toLittleEndian(0, 2); // no comment
  BinaryFile.saveBinary(containerPath, parts.concat(directory, end).join(""));
}

/**
  Writes the container with the zip program of macOS, run in the contents folder, and returns undefined, or the reason
  when the container is not written. The program gets no path that depends on the output file, so no name has to be
  quoted for it: it writes a file beside the contents folder, which then becomes the container.
*/
function runZipProgram() {
  var name = "mdes-" + new Date().getTime() + ".zip";
  var path = FileSystem.getCombinedPath(FileSystem.getFolderPath(containerPath), name);
  var code;
  try {
    code = execute("/usr/bin/zip", "-r -q -X -D ../" + name + " .", true, containerFolder);
    if (code == 0 && FileSystem.isFile(path)) {
      if (FileSystem.isFile(containerPath)) {
        FileSystem.remove(containerPath); // the empty output file, or an older container
      }
      FileSystem.moveFile(path, containerPath);
      return undefined;
    }
  } catch (e) {
    // the program did not run, or the file could not be moved
  }
  try {
    FileSystem.remove(path);
  } catch (e) {
    // the program wrote no file
  }
  return "a file in it is 16 MB or larger, and the zip program of macOS did not write it";
}

/** Returns the value as the given number of bytes, lowest first, one character per byte. */
function toLittleEndian(value, bytes) {
  var result = "";
  for (var i = 0; i < bytes; ++i) {
    result += String.fromCharCode(value % 256);
    value = Math.floor(value / 256);
  }
  return result;
}

/** Returns the text as UTF-8, one character per byte. */
function toUtf8(text) {
  var result = "";
  for (var i = 0; i < text.length; ++i) {
    var code = text.charCodeAt(i);
    if (code >= 0xd800 && code < 0xdc00 && i + 1 < text.length) { // the first half of a character above U+FFFF
      code = 0x10000 + ((code - 0xd800) << 10) + (text.charCodeAt(++i) - 0xdc00);
    }
    if (code < 0x80) {
      result += String.fromCharCode(code);
    } else if (code < 0x800) {
      result += String.fromCharCode(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
    } else if (code < 0x10000) {
      result += String.fromCharCode(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    } else {
      result += String.fromCharCode(0xf0 | (code >> 18), 0x80 | ((code >> 12) & 0x3f), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    }
  }
  return result;
}

var crcTable; // the CRC-32 of each byte value

/** Returns the CRC-32 a zip file states for the data, a string with one character per byte. */
function getCrc32(data) {
  if (!crcTable) {
    crcTable = [];
    for (var n = 0; n < 256; ++n) {
      var c = n;
      for (var k = 0; k < 8; ++k) {
        c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
      }
      crcTable.push(c);
    }
  }
  var crc = -1;
  for (var i = 0; i < data.length; ++i) {
    crc = crcTable[(crc ^ data.charCodeAt(i)) & 0xff] ^ (crc >>> 8);
  }
  return (crc ^ -1) >>> 0;
}

// Function to preprocess JSON data, handling nested objects and arrays
function preprocessJson(data) {
  if (Array.isArray(data)) {
    // If data is an array, recursively preprocess each element in the array
    return data.map(preprocessJson);
  } else if (data !== null && typeof data === "object") {
    // If data is a non-null object, create a new object to store processed properties
    var newObj = {};
    for (var key in data) {
      // Check if the current property is 'Contour'
      if (key === "Contour") {
        // Wrap the preprocessed 'Contour' data in an object with a "_nested" key
        newObj[key] = [{"_nested":preprocessJson(data[key])}];
      } else {
        // Recursively preprocess other properties
        newObj[key] = preprocessJson(data[key]);
      }
    }
    return newObj; // Return the new object with processed properties
  }
  return data; // Return the data if it's neither an array nor an object
}

/** Close off the XML */
function closeJobSetup() {
  var builderOptions = {
    format              : true,
    ignoreAttributes    : false,
    attributeNamePrefix : "@",
    suppressEmptyNode        : true,
    suppressBooleanAttributes: false, // write is_active="true", not a bare attribute
    alwaysCreateTextNode     : false,
  };

  var xmlDataStr = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n" + json2xml(preprocessJson(xmlObject), builderOptions);
  var xmlLines = xmlDataStr.replace(/<Contour>\s*<_nested>/g, "<Contour>").replace(/<\/_nested>\s*<\/Contour>/g, "</Contour>").split("\n");
  var filterNestedLines = xmlLines.filter((line) => !line.includes("_nested>"));
  xmlDataStr = filterNestedLines.join("\n");

  if (outputAsJSON) {
    write(JSON.stringify(xmlObject, 2, 2));
  } else {
    var xmlPath = FileSystem.getCombinedPath(containerFolder, containerName + ".xml");
    var reason = retryFileOperation(function () {
      var file = new TextFile(xmlPath, true, "utf-8");
      file.write(xmlDataStr);
      file.close();
    }, fileRetryTime);
    if (reason) {
      fileError(subst(localize("Cannot write the file '%1'"), xmlPath), reason);
    }
    containerFiles.push({name:containerName + ".xml", path:xmlPath});
  }
}

/** XML Job setup information */
function createJobSetup() {
  xmlObject.MDESEquipment = {
    "@version": jobSetupVersion,
  };
}

/**
  Create the library. MDES keeps in the library only the items that are not in use on the machine. Every tool of the
  program is mounted in the magazine and every stock and fixture in its setup mounting, so the library holds only the
  single root folder the schema requires.
*/
function createLibrary() {
  xmlObject.MDESEquipment.Library = {
    "@name": toAsciiString(programName),
    "@uuid": generateUID(),
  };
  xmlObject.MDESEquipment.Library.Folder = {
    "@name": "",
    "@uuid": generateUID()
  };

  createToolItems();
}

/** Returns the name of a stock or fixture, with the setup when the program has several sets of meshes. */
function getMeshItemName(name, meshSet) {
  return (meshSets.length > 1) ? name + " " + meshSet.setupName : name;
}

function createStockItem(u, meshSet) {
  return (
    {
      "@name"  : getMeshItemName("stock", meshSet),
      "@uuid"  : generateUID(),
      Connector: {
        "@name"     : "",
        "@uuid"     : u,
        "@transform": "none",
        "@origin"   : "Zero",
        "@direction": "MachineSide"
      },
      Model: {
        "@transform": "none",
        MeshGeometry: {
          /*eslint-disable*/
          "@length_unit": lengthUnit,
          "@mesh_folder_index": meshSet.stockIndex,
          "@original_path": FileSystem.getFilename(meshSet.stock)
          /*eslint-enable*/
        },
        Material: {
          "@color": mdesColors.stock
        }
      },
      Target: (meshSet.part ? {
        "@transform" : "none",
        MeshGeometry: {
          /*eslint-disable*/
          "@length_unit": lengthUnit,
          "@mesh_folder_index": meshSet.partIndex,
          "@original_path": FileSystem.getFilename(meshSet.part)
          /*eslint-enable*/
        },
        Material: {
          "@color": mdesColors.target
        }
      } : {
        "@transform" : "none",
        EmptyGeometry: "",
        Material     : {
          "@color": mdesColors.target
        }
      })
    }
  );
}

function toAsciiString(input) {
  /*eslint-disable*/
  // Replace any character that is not an ASCII character with an empty string
  return input.toString().replace(/[^\x00-\x7F]/g, "");
  /*eslint-enable*/
}

function createFixtureItem(u, meshSet) {
  return (
    {
      "@name"  : getMeshItemName("fixture", meshSet),
      "@uuid"  : generateUID(),
      Connector: {
        "@name"     : "",
        "@uuid"     : u,
        "@transform": "none",
        "@origin"   : "Zero",
        "@direction": "MachineSide"
      },
      Model: {
        "@transform": "none",
        MeshGeometry: {
          /*eslint-disable*/
          "@length_unit": lengthUnit,
          "@mesh_folder_index": meshSet.fixtureIndex,
          "@original_path": FileSystem.getFilename(meshSet.fixture)
          /*eslint-enable*/
        },
        Material: {
          "@color": mdesColors.fixture
        }
      }
    }
  );
}

/** Generate a random UUID. The result will be a UUID string */

// Initialize the global variables for GUID generation
var guidInt = 100000001;
var guidIncrement = 1;

function generateUID() {
  // Generate a HEX representation of the current guidInt
  var hex = guidInt.toString().hexEncode(); // Convert guidInt to a hex string using the custom hexEncode method
  guidInt += guidIncrement; // Increment guidInt for the next UID generation

  var GUIDstr = "00000000-0000-4000-d000-000000000000"; // Template for the GUID
  var newGUID = ""; // Initialize an empty string for the new GUID

  // Iterate over each character in the GUID template
  for (var i = 0; i < GUIDstr.length; ++i) {
    char = GUIDstr.charAt(i); // Get the current character from the template
    // Replace characters in the template except '4', 'd', and '-'
    if (char != "4" && char != "d" && char != "-") {
      newGUID += hex.charAt(i); // Replace with corresponding character from the hex string
    } else {
      newGUID += char; // Retain the '4', 'd', and '-' characters from the template
    }
  }
  return newGUID; // Return the newly generated GUID
}

/*eslint-disable*/
// Add a method to the String prototype to encode a string as hexadecimal
String.prototype.hexEncode = function () {
  var hex, i;
  var result = ""; // Initialize an empty result string
  // Iterate over each character in the string
  for (i = 0; i < this.length; i++) {
    hex = this.charCodeAt(i).toString(16); // Get the hexadecimal representation of the character's Unicode value
    result += ("000" + hex).slice(-4); // Pad the hexadecimal string with leading zeros and take the last four characters
  }
  return result; // Return the resulting hexadecimal string
};
/*eslint-enable*/

// Function to split a line at a given y-coordinate
function splitLineAtY(line, splitY) {
  var [start, end] = line; // Destructure the start and end points of the line
  var t = (splitY - start[1]) / (end[1] - start[1]); // Calculate the interpolation factor t
  var splitX = start[0] + t * (end[0] - start[0]); // Calculate the x-coordinate of the split point
  return [
    [start, [splitX, splitY]], // First segment from start to the split point
    [[splitX, splitY], end] // Second segment from the split point to the end
  ];
}

// Function to split an arc at a given y-coordinate
function splitArcAtY(arc, splitY) {
  var [start, end, center, direction] = arc; // Destructure the arc properties
  var [cx, cy] = center; // Center of the arc
  var radius = Math.hypot(start[0] - cx, start[1] - cy); // Calculate the radius of the arc
  var dx = Math.sqrt(radius * radius - (splitY - cy) * (splitY - cy)); // Calculate the horizontal distance from the center to the intersection points
  var ix1 = cx + dx; // First intersection x-coordinate
  var ix2 = cx - dx; // Second intersection x-coordinate

  var intersectionPoints = [
    [ix1, splitY], // First intersection point
    [ix2, splitY] // Second intersection point
  ];

  let intersection; // Variable to store the chosen intersection point
  for (var point of intersectionPoints) {
    var angle = Math.atan2(point[1] - cy, point[0] - cx); // Calculate the angle of the point relative to the center
    var startAngle = Math.atan2(start[1] - cy, start[0] - cx); // Calculate the angle of the start point
    var endAngle = Math.atan2(end[1] - cy, end[0] - cx); // Calculate the angle of the end point

    // Check if the point is within the arc's angle range based on the direction
    if (direction === "CW" && startAngle <= angle && angle <= endAngle) {
      intersection = point;
      break;
    } else if (direction === "CCW" && startAngle >= angle && angle >= endAngle) {
      intersection = point;
      break;
    }
  }

  if (!intersection) {
    error("No valid intersection found."); // Throw an error if no valid intersection is found
  }

  return [
    [start, intersection, center, direction], // First arc segment
    [intersection, end, center, direction] // Second arc segment
  ];
}

// Function to check if a line crosses a given y-coordinate
function doesLineCrossY(line, splitY) {
  var [start, end] = line; // Destructure the start and end points of the line
  return (start[1] <= splitY && end[1] >= splitY) || (start[1] >= splitY && end[1] <= splitY); // Check if the line crosses the y-coordinate
}

// Function to tell on which side of a given y-coordinate a line lies: -1 at or below it (the first profile),
// 1 at or above it (the second), 0 across it. A line that only touches the y-coordinate with one end stays
// whole: split there, it left a segment of no length in the other profile, and so a point of the cutter's
// radius in the shank's outline. A flat line on the y-coordinate (the step between the flutes and the shank)
// goes to the profile whose outline it does not double back in: the first where it runs towards the axis
// (the top of a cutter wider than its shank), the second where it runs away from it (the bottom of a wider
// shank).
function getLineSideOfY(line, splitY) {
  var tolerance = 1e-5;
  var [start, end] = line; // Destructure the start and end points of the line
  var below = start[1] <= splitY + tolerance && end[1] <= splitY + tolerance;
  var above = start[1] >= splitY - tolerance && end[1] >= splitY - tolerance;
  if (below && above) {
    return Math.abs(end[0]) < Math.abs(start[0]) ? -1 : 1; // A flat line on the y-coordinate
  }
  return below ? -1 : (above ? 1 : 0);
}

// Function to check if an arc crosses a given y-coordinate
function doesArcCrossY(arc, splitY) {
  var [start, end, center, direction] = arc; // Destructure the arc properties
  var [cx, cy] = center; // Center of the arc

  var startAngle = Math.atan2(start[1] - cy, start[0] - cx); // Calculate the angle of the start point
  var endAngle = Math.atan2(end[1] - cy, end[0] - cx); // Calculate the angle of the end point
  var radius = Math.hypot(start[0] - cx, start[1] - cy); // Calculate the radius of the arc

  if (Math.abs(splitY - cy) > radius) {
    return false; // If the y-coordinate is outside the circle, return false
  }

  var dx = Math.sqrt(radius * radius - (splitY - cy) * (splitY - cy)); // Calculate the horizontal distance from the center to the intersection points
  var ix1 = cx + dx; // First intersection x-coordinate
  var ix2 = cx - dx; // Second intersection x-coordinate

  var intersectionAngles = [Math.atan2(splitY - cy, ix1 - cx), Math.atan2(splitY - cy, ix2 - cx)]; // Calculate the angles of the intersection points

  // Check if any of the intersection angles are within the arc's angle range
  return intersectionAngles.some((angle) => {
    if (direction === "CW") {
      return startAngle <= angle && angle <= endAngle;
    } else {
      return startAngle >= angle && angle >= endAngle;
    }
  });
}

// Function to join a step out and back on one height into one line. Fusion's profile of a tool whose neck is
// thinner than its shank steps out to the shank's diameter at the top of the flutes and back in to the neck, on
// one height. Split at that height, the step out went to one part and the step back to the other, so the
// non-cutting part began at the shank's radius and sloped in to the top of the neck: a cone that the tool does
// not have. Joined, the two steps are the one line from the flutes to the neck. Only two flat lines that run in
// opposite directions are joined: any other line is left as Fusion gives it.
function joinFlatSteps(shapes) {
  var tolerance = 1e-5;
  var getRun = function (shape) { // how far a flat line runs away from the axis; undefined for any other shape
    var flat = shape.type == "line" && Math.abs(shape.points[0][1] - shape.points[1][1]) < tolerance;
    return flat ? shape.points[1][0] - shape.points[0][0] : undefined;
  };
  var joined = [];
  for (var i = 0; i < shapes.length; ++i) {
    var shape = shapes[i];
    var last = joined.length > 0 ? joined[joined.length - 1] : undefined;
    var run = getRun(shape);
    var lastRun = last ? getRun(last) : undefined;
    var back = run !== undefined && lastRun !== undefined &&
      Math.abs(run) > tolerance && Math.abs(lastRun) > tolerance && (run > 0) != (lastRun > 0) &&
      Math.abs(last.points[1][1] - shape.points[0][1]) < tolerance;
    if (back) {
      joined[joined.length - 1] = {type:"line", points:[last.points[0], shape.points[1]]};
    } else {
      joined.push(shape);
    }
  }
  return joined;
}

// Function to split a profile of shapes at a given y-coordinate
function splitProfileAtY(shapes, splitY) {
  var profile1 = []; // First profile segment
  var profile2 = []; // Second profile segment

  /*eslint-disable*/
  var addShape = (profile, shape) => {
    if (shape.points.length < 2) {
      return; // Skip shapes without valid start and end points
    }
    profile.push(shape); // Add shape to the profile
  };
  /*eslint-enable*/

  for (var shape of shapes) {
    if (shape.type === "line") {
      var side = getLineSideOfY(shape.points, splitY); // A line that only touches the y-coordinate is not split
      if (side < 0) {
        addShape(profile1, shape); // The line lies at or below the y-coordinate
      } else if (side > 0) {
        addShape(profile2, shape); // The line lies at or above the y-coordinate
      } else if (doesLineCrossY(shape.points, splitY)) {
        var [line1, line2] = splitLineAtY(shape.points, splitY); // Split the line at the y-coordinate
        if (!JSON.stringify(line1[1]).includes("null")) {
          addShape(profile1, {type:"line", points:line1}); // Add the first segment to the first profile
        }
        if (!JSON.stringify(line2[1]).includes("null")) {
          addShape(profile2, {type:"line", points:line2}); // Add the second segment to the second profile
        }
      } else {
        if (shape.points[0][1] < splitY) {
          addShape(profile1, shape); // Add the line to the first profile if it is below the y-coordinate
        } else {
          addShape(profile2, shape); // Add the line to the second profile if it is above the y-coordinate
        }
      }
    } else if (shape.type === "arc") {
      if (doesArcCrossY(shape.points, splitY)) {
        var [arc1, arc2] = splitArcAtY(shape.points, splitY); // Split the arc at the y-coordinate
        addShape(profile1, {type:"arc", points:arc1}); // Add the first segment to the first profile
        addShape(profile2, {type:"arc", points:arc2}); // Add the second segment to the second profile
      } else {
        if (shape.points[0][1] < splitY) {
          addShape(profile1, shape); // Add the arc to the first profile if it is below the y-coordinate
        } else {
          addShape(profile2, shape); // Add the arc to the second profile if it is above the y-coordinate
        }
      }
    }
  }

  return [profile1, profile2]; // Return the two split profiles
}

// Function to split a probe's cutter profile into its ball and its stem. The profile draws the lower half of
// the ball up to its equator, at the height of the ball's radius, where it steps in to the stem, so the split
// falls on the corner between the ball and the stem and cuts no shape. (splitProfileAtY at that height would
// drop the step, a line lying on the split height, and split the arc at its end into an empty arc.)
// Returns undefined where the profile has no corner at that height, so the caller splits at the flute length.
function splitProbeProfile(shapes, ballRadius) {
  var tolerance = 1e-5;
  var ball = [];
  var stem = [];
  for (var shape of shapes) {
    var top = Math.max(shape.points[0][1], shape.points[1][1]);
    var bottom = Math.min(shape.points[0][1], shape.points[1][1]);
    if (stem.length == 0 && top <= ballRadius + tolerance) {
      ball.push(shape); // the ball, and the step in to the stem
    } else if (bottom >= ballRadius - tolerance) {
      stem.push(shape);
    } else {
      return undefined; // the profile crosses the ball's equator inside a shape
    }
  }
  if (ball.length == 0 || stem.length == 0 || Math.abs(stem[0].points[0][1] - ballRadius) > tolerance) {
    return undefined;
  }
  return [ball, stem];
}

// Function to get the name written for a tool
function getToolName(tool) {
  // Determine the tool name, prioritizing the description, if available
  var toolName = tool.description != "" ? toAsciiString(tool.description) : getToolTypeName(tool.type) + " D" + spatialFormat.format(tool.diameter) + lengthSuffix;
  return toolName.replace(/"/g, ""); // Remove any quotes from the tool name
}

// Function to get the ID the controller calls a tool by: its number, or its name where the number is 0,
// for controllers that call a tool by a name instead of a number
function getToolId(tool) {
  return (tool.number > 0) ? tool.number.toString() : getToolName(tool);
}

// Function to get how a message names a tool
function getToolLabel(tool) {
  return (tool.number > 0) ? tool.number + " (" + getToolName(tool) + ")" : getToolName(tool);
}

// Function to tell whether two tools have the same cutter and holder
function isSameTool(a, b) {
  var same = function (x, y) {
    return Math.abs(x - y) < 1e-6;
  };
  return a.type == b.type && same(a.diameter, b.diameter) && same(a.cornerRadius, b.cornerRadius) &&
    same(a.taperAngle, b.taperAngle) && same(a.fluteLength, b.fluteLength) && same(a.bodyLength, b.bodyLength) &&
    same(a.overallLength, b.overallLength) && a.holderDescription == b.holderDescription;
}

// Function to get the tools numbered 0 (called by name) from the operations, one per name, in the order of first use.
// The tool table keeps one tool per number, so it has only the first of them.
function getNamedTools() {
  var named = [];
  var byId = {};
  var warned = {};
  for (var i = 0; i < getNumberOfSections(); ++i) {
    var tool = getSection(i).getTool();
    if (!tool || tool.number > 0) {
      continue;
    }
    var id = getToolId(tool);
    if (!byId.hasOwnProperty(id)) {
      byId[id] = tool;
      named.push(tool);
    } else if (!isSameTool(byId[id], tool) && !warned.hasOwnProperty(id)) {
      warned[id] = true;
      warning(subst(localize("Operations use different tools named '%1'. Only the first is written, and the controller cannot tell them apart."), id));
    }
  }
  return named;
}

// Function to get the tools for the magazine: the tool table's, one per tool number, with the tools numbered 0
// taken from the operations instead, where the first of them stands in the table
function getMagazineTools() {
  var result = [];
  var namedDone = false;
  var tools = getToolTable(); // Retrieve the table of tools
  for (var i = 0; i < tools.getNumberOfTools(); ++i) {
    var tool = tools.getTool(i);
    if (tool.number > 0) {
      result.push(tool);
    } else if (!namedDone) {
      namedDone = true;
      var named = getNamedTools();
      result = result.concat(named.length > 0 ? named : [tool]);
    }
  }
  return result;
}

// Function to create the tools mounted in the magazine, one per tool number, or per name for a tool numbered 0
function createToolItems() {
  var magazine = {
    "@name"     : "magazine1",
    "@uuid"     : generateUID(),
    ToolMounting: []
  };

  var tools = getMagazineTools();
  if (tools.length > 0) { // Check if there are any tools
    for (var i = 0; i < tools.length; ++i) {
      var tool = tools[i]; // Get the current tool
      var toolName = getToolName(tool);
      if (tool.number == 0 && tool.description == "") {
        warning(subst(localize("A tool has number 0 and no description. Its ID is the name '%1'."), toolName));
      }
      var mounting = {
        "@name": (tool.number > 0) ? "T" + tool.number : toolName,
        "@uuid": generateUID()
      };
      var toolItem = {
        "@name": toolName,
        "@uuid": generateUID()
      };
      if (tool.number > 0) { // tool_number is a number; a tool called by name has none
        toolItem["@tool_number"] = tool.number.toString();
      }
      var outlineType = getOutlineToolType(tool);
      if (outlineType) { // an outline states no tool type: Blockwise NC reads it from this entry
        toolItem.CustomAttribute = {"@key":"blockwise.tool.type", "@value":outlineType};
      }
      toolItem.ConstrainedToolComponent = {
        "@name"     : toolName,
        "@uuid"     : generateUID(),
        ToolAssembly: createToolAssembly(tool)
      };
      mounting.Tool = toolItem;
      magazine.ToolMounting.push(mounting);
    }
  }
  if (magazine.ToolMounting.length > 0) {
    magazineObject = magazine;
  }
}

// Function to create the assembly of a tool: holder and cutter, every element with new UUIDs
function createToolAssembly(tool) {
  var holder = tool.holder; // Get the holder of the current tool
  var toolName = getToolName(tool);
  var cutter = createCuttingTool(tool, toolName);
  var cutterNode = {};
  cutterNode[cutter.key] = cutter.value;
  cutterNode.ConnectorReference = {
    "@ref_uuid": cutter.connectorUID
  };

  var toolToPush = {
    "@name"      : toolName,
    "@uuid"      : generateUID(),
    "@nc_tool_id": getToolId(tool)
  };

  if (!(holder && holder.hasSections())) { // without a holder the cutter is the only node
    warning(subst(localize("Tool %1 has no holder. It is written in the magazine as the cutter alone."), getToolLabel(tool)));
    toolToPush.ToolNode = cutterNode;
    return toolToPush;
  }

  var holderUID = generateUID(); // Generate a unique ID for the holder
  var fluteUID = generateUID(); // Generate a unique ID for the flute
  // Create the initial tool object to be added
  toolToPush.ToolNode = {
    AdaptiveItem: {
      "@name"  : (tool.holderDescription ? toAsciiString(tool.holderDescription) : toolName + " Holder"),
      "@uuid"  : generateUID(),
      Connector: [{
        "@name"     : "",
        "@uuid"     : holderUID,
        "@transform": "none",
        "@origin"   : "PositiveExtentZ",
        "@direction": "MachineSide"
      }, {
        "@name"     : "",
        "@uuid"     : fluteUID,
        "@transform": "none",
        "@origin"   : "NegativeExtentZ",
        "@direction": "WorkpieceSide"
      }],
      "Model": {}
    },
    Connection: [{
      ConnectorReference: {
        "@ref_uuid": fluteUID,
      },
      ToolNode: cutterNode
    }],
    ConnectorReference: {
      "@ref_uuid": holderUID
    }
  };

  var holderObject = {
    "@transform"    : "none",
    RevolvedGeometry: {
      "@length_unit": lengthUnit,
      Contour       : {
        Point2D: []
      }
    },
    Material: {
      "@color": mdesColors.holder
    }
  };
  var points = getHolderOutline(tool);
  for (var j = 0; j < points.length; ++j) {
    holderObject.RevolvedGeometry.Contour.Point2D.push({
      "@x": xyzFormat.format(points[j].x),
      "@y": xyzFormat.format(points[j].y)
    });
  }

  toolToPush.ToolNode.AdaptiveItem.Model = holderObject; // Assign the holder geometry to the tool object
  return toolToPush;
}

/**
  Returns the outline of the holder, from its nose (y 0) up to the gauge line, as points {x: radius, y: height}, closed
  on the axis at both ends. Fusion's holder profile also holds what is above the gauge line (the taper and the pull
  stud), which sits inside the spindle: it is cut off, so the top of the outline is where the spindle holds the tool.
  The gauge line is the assembly gauge length (tool tip to gauge line) less the length of the tool below the holder.
  When Fusion gives no gauge length, or one outside the holder, the whole profile is written.
*/
function getHolderOutline(tool) {
  var holder = tool.holder;
  var points = [{x:0, y:0}];
  var y = 0;
  for (var j = 0; j < holder.getNumberOfSections(); ++j) {
    y += holder.getLength(j);
    points.push({x:holder.getDiameter(j) / 2, y:y});
  }
  var gauge = tool.getAssemblyGaugeLength() - tool.bodyLength; // the gauge line above the nose of the holder
  if (!(gauge > 1e-6 && gauge < y - 1e-6)) {
    points.push({x:0, y:y});
    return points;
  }
  var cropped = [points[0]];
  for (var i = 1; i < points.length; ++i) {
    var a = points[i - 1];
    var b = points[i];
    if (b.y <= gauge) {
      cropped.push(b);
      continue;
    }
    if (a.y < gauge) { // the section crosses the gauge line: its radius there
      cropped.push({x:a.x + (b.x - a.x) * (gauge - a.y) / (b.y - a.y), y:gauge});
    }
    break;
  }
  cropped.push({x:0, y:gauge});
  return cropped;
}

// Function to tell whether a tool's shaft is given in sections: a neck above the flutes, a taper up to the shank.
// A parametric tool has one shank diameter, so such a tool is written as its outline, which has the sections.
function hasShaftSections(tool) {
  var shaft = tool.shaft;
  return !!(shaft && typeof shaft.hasSections == "function" && shaft.hasSections());
}

// Function to get the parametric tool a tool is written as, or undefined where it is written as its outline: a
// tool MDES has no parametric type for, and a tool whose shaft has sections. Where the outline of such a tool
// lacks a part (nothing of it is above the flutes below the holder, or nothing below them), the sections are
// not in it either, and the tool stays parametric: an outline with an empty part is one a reader may not draw.
function getWrittenParametricTool(tool) {
  var parametric = getParametricTool(tool);
  if (!parametric || !hasShaftSections(tool)) {
    return parametric;
  }
  var models = getCutterModels(tool);
  var whole = !isEmptyContour(getContour(models[0])) && !isEmptyContour(getContour(models[1]));
  return whole ? undefined : parametric;
}

// Function to get the tool type Blockwise NC reads for a tool written as an outline only because its shaft has
// sections (the blockwise.tool.type entry on its Tool), or undefined for any other tool. An outline states no
// tool type, and a reader can tell a ball or a bull nose from its tip but not an end mill from a reamer. The
// names are Blockwise NC's, and each is the type it reads from the parametric tool this one would be without
// the sections: a CentreCuttingEndMill is a ball from a CornerRadius of 99.5 % of half its diameter.
function getOutlineToolType(tool) {
  var parametric = getParametricTool(tool);
  if (!parametric || getWrittenParametricTool(tool)) {
    return undefined;
  }
  switch (parametric.toolType) {
  case "CentreCuttingEndMill":
    if (!(tool.cornerRadius > 0)) {
      return "endmill";
    }
    return (tool.cornerRadius >= (tool.diameter / 2) * 0.995) ? "ballmill" : "bullmill";
  case "BallNosedEndMill":
    return "ballmill";
  case "TwistDrill":
    return "drill";
  case "SpotDrill":
    return "spotdrill";
  case "CylindricalReamer":
    return "reamer";
  }
  return undefined;
}

/** Returns the MDES tool type and ISO parameters of a Fusion tool, or undefined when MDES has no matching parametric type. */
function getParametricTool(tool) {
  var dc = tool.diameter;
  var apmx = tool.fluteLength;
  var lpr = tool.bodyLength; // length below the holder
  var oal = Math.max(tool.overallLength, lpr);
  if (!(dc > 0 && apmx > 0 && lpr > 0)) {
    return undefined;
  }
  var parameters = [];
  var addLength = function (name, value) {
    if (value > 0) {
      parameters.push({"@parameter":name, "@value":mdesLengthFormat.format(value) + lengthSuffix});
    }
  };
  var addAngle = function (name, value) {
    parameters.push({"@parameter":name, "@value":mdesAngleFormat.format(toDeg(value)) + "deg"});
  };
  var isStraight = Math.abs(tool.taperAngle) < 1e-9;
  var toolType;
  switch (tool.type) {
  case TOOL_MILLING_END_FLAT:
  case TOOL_MILLING_END_BULLNOSE:
    if (!isStraight || tool.cornerRadius > dc / 2) {
      return undefined;
    }
    toolType = "CentreCuttingEndMill";
    addLength("CuttingDiameter", dc);
    addLength("DepthOfCutMaximum", apmx);
    addLength("OverallLength", oal);
    addLength("ProtrudingLength", lpr);
    addLength("ShankDiameter", tool.shaftDiameter);
    addLength("CornerRadius", tool.cornerRadius);
    break;
  case TOOL_MILLING_END_BALL:
    if (!isStraight) {
      return undefined;
    }
    toolType = "BallNosedEndMill";
    addLength("CuttingDiameter", dc);
    addLength("DepthOfCutMaximum", apmx);
    addLength("OverallLength", oal);
    addLength("ProtrudingLength", lpr);
    addLength("ShankDiameter", tool.shaftDiameter);
    addLength("ProfileRadius", dc / 2);
    break;
  case TOOL_DRILL:
  case TOOL_DRILL_SPOT:
    if (!(tool.taperAngle > 0 && tool.taperAngle < Math.PI)) { // the point angle is required
      return undefined;
    }
    toolType = (tool.type == TOOL_DRILL) ? "TwistDrill" : "SpotDrill";
    addLength("CuttingDiameter", dc);
    addLength("UsableLength", apmx);
    addLength("OverallLength", oal);
    addLength("ProtrudingLength", lpr);
    addLength("ShankDiameter", tool.shaftDiameter);
    addAngle("PointAngle", tool.taperAngle);
    break;
  case TOOL_REAMER:
    if (!isStraight) {
      return undefined;
    }
    toolType = "CylindricalReamer";
    addLength("CuttingDiameter", dc);
    addLength("DepthOfCutMaximum", apmx);
    addLength("OverallLength", oal);
    addLength("ProtrudingLength", lpr);
    addLength("ShankDiameter", tool.shaftDiameter);
    break;
  default:
    return undefined;
  }
  return {toolType:toolType, parameters:parameters, overallLength:oal, protrudingLength:lpr};
}

// Function to create the cutter: parametric where MDES has the tool type and the shaft has no sections, else the
// revolved outline (getWrittenParametricTool)
function createCuttingTool(tool, toolName) {
  var connectorUID = generateUID(); // connector at the top of the part below the holder
  var processTypes = (tool.type == TOOL_PROBE) ? "Probing" : "Milling";
  var parametric = getWrittenParametricTool(tool);
  if (parametric) {
    var insideHolder = parametric.overallLength - parametric.protrudingLength;
    var parametricCuttingTool = {
      "@name"         : toolName,
      "@uuid"         : generateUID(),
      "@tool_type"    : parametric.toolType,
      "@process_types": processTypes,
      Connector       : {
        "@name"     : "",
        "@uuid"     : connectorUID,
        "@transform": insideHolder > 1e-6 ? "translateZ(" + mdesLengthFormat.format(-insideHolder) + lengthSuffix + ")" : "none",
        "@origin"   : "PositiveExtentZ",
        "@direction": "MachineSide"
      },
      ToolParameterSet: {
        ToolParameterData: parametric.parameters
      },
      Material: {"@color":mdesColors.toolCutting}
    };
    if (tool.numberOfFlutes > 0) {
      parametricCuttingTool["@flute_count"] = tool.numberOfFlutes.toString();
    }
    return {key:"ParametricCuttingTool", value:parametricCuttingTool, connectorUID:connectorUID};
  }

  // The cutter profile is the part of the tool below the holder (its height is tool.bodyLength, not
  // tool.overallLength), so the connector at its top needs no offset.
  var probe = tool.type == TOOL_PROBE;
  var [CuttingModel, NonCuttingModel] = getCutterModels(tool);

  var ModelCuttingTool = {
    "@name"         : toolName,
    "@uuid"         : generateUID(),
    "@process_types": processTypes,
    Connector       : {
      "@name"     : "",
      "@uuid"     : connectorUID,
      "@transform": "none",
      "@origin"   : "PositiveExtentZ",
      "@direction": "MachineSide"
    },
    CuttingModel   : getRevolvedModel(getContour(CuttingModel), probe ? mdesColors.probeTip : mdesColors.toolCutting),
    NonCuttingModel: getRevolvedModel(getContour(NonCuttingModel), probe ? mdesColors.probeShaft : mdesColors.toolShank)
  };
  if (tool.numberOfFlutes > 0) {
    ModelCuttingTool["@flute_count"] = tool.numberOfFlutes.toString();
  }
  return {key:"ModelCuttingTool", value:ModelCuttingTool, connectorUID:connectorUID};
}

// Function to get the two parts of a tool's outline, cutting and non-cutting, from Fusion's cutter profile
function getCutterModels(tool) {
  var cutter = tool.getCutterProfile(); // Get the cutter profile of the tool
  var cutterObject = []; // Array to hold the cutter profile entities
  for (var k = 0; k < cutter.getNumberOfEntities() / 2; ++k) {
    var entity = cutter.getEntity(k); // Get the current entity in the cutter profile
    var start = entity.start; // Get the start point of the entity
    var end = entity.end; // Get the end point of the entity
    // Determine if the entity is an arc
    var arc = ((cutter.getEntity(k).clockwise == true) || cutter.getEntity(k).center.length > 1e-4);
    var center = entity.center; // Get the center point of the entity
    if (arc) {
      cutterObject.push({
        type  : "arc",
        points: [[start.x, start.y], [end.x, end.y], [center.x, center.y], entity.clockwise ? "CW" : "CCW"]
      });
    } else {
      cutterObject.push({
        type  : "line",
        points: [[start.x, start.y], [end.x, end.y]]
      });
    }
  }

  cutterObject = joinFlatSteps(cutterObject);

  // Split the cutter profile into cutting and non-cutting models: a probe's at the top of its ball, any other tool's at its flute length
  var ballSplit = (tool.type == TOOL_PROBE) ? splitProbeProfile(cutterObject, tool.diameter / 2) : undefined;
  return ballSplit || splitProfileAtY(cutterObject, tool.fluteLength);
}

// Function to get the contour of a part of the cutter profile, from the axis back to the axis, in profile order
function getContour(model) {
  var contour = [];
  var add = function (geometry) {
    if (contour.length == 0 || JSON.stringify(geometry) != JSON.stringify(contour[contour.length - 1])) {
      contour.push(geometry);
    }
  };
  var getPoint = function (x, y) {
    return getMDESGeometry({type:"line", points:[[x, y], [x, y]]});
  };
  if (model.length == 0) {
    return contour;
  }
  var first = model[0].points[0];
  var last = model[model.length - 1].points[1];
  add(getPoint(0, first[1]));
  add(getPoint(first[0], first[1]));
  for (var g = 0; g < model.length; g++) {
    add(getMDESGeometry(model[g]));
  }
  add(getPoint(0, last[1]));
  return contour;
}

// Function to tell whether a contour has too few points to be a geometry
function isEmptyContour(contour) {
  return contour.length < 2;
}

// Function to get a revolved model, or an empty one when there is no contour
function getRevolvedModel(contour, color) {
  if (isEmptyContour(contour)) {
    return {"@transform":"none", EmptyGeometry:"", Material:{"@color":color}};
  }
  return {
    "@transform"    : "none",
    RevolvedGeometry: {
      "@length_unit": lengthUnit,
      Contour       : contour
    },
    Material: {"@color":color}
  };
}

// Function to get the MDES geometry of an entity
function getMDESGeometry(entity) {
  if (entity.type == "line") {
    return {
      "Point2D": {
        "@x": outlineFormat.format(entity.points[1][0]),
        "@y": outlineFormat.format(entity.points[1][1])
      }
    };
  } else { // arc
    return {
      "Arc2D": {
        "@center"            : outlineFormat.format(entity.points[2][0]) + "," + outlineFormat.format(entity.points[2][1]),
        "@end"               : outlineFormat.format(entity.points[1][0]) + "," + outlineFormat.format(entity.points[1][1]),
        "@rotation_direction": (entity.points[3] == "CCW" ? "counter" : "") + "clockwise"
      }
    };
  }
}

function movePointByDistance(point, vector, distance) {
  // Calculate the magnitude of the vector
  var magnitude = Math.sqrt(vector.x * vector.x + vector.y * vector.y + vector.z * vector.z);
  // If the magnitude is zero, return the original point
  if (magnitude === 0) {
    return point;
  }
  // Normalize the vector by dividing each component by the magnitude
  var normalized = new Vector(vector.x / magnitude, vector.y / magnitude, vector.z / magnitude);
  // Multiply each component of the normalized vector by the distance
  var scaled = [normalized.x * distance, normalized.y * distance, normalized.z * distance];
  // Add the scaled components to the point coordinates
  point.x += scaled[0];
  point.y += scaled[1];
  point.z += scaled[2];
  return new Vector(point.x, point.y, point.z);
}

/** Returns the work offset entry for the given setup name and work offset ("name/number"). */
function getWorkOffsetEntry(key) {
  for (var i = 0; i < workOffsets.length; ++i) {
    if (workOffsets[i].key == key) {
      return workOffsets[i];
    }
  }
  return undefined;
}

/**
  Returns the display name of a work offset. The work_offset attribute itself is Fusion's work offset number: Fusion
  gives no G-code, and the control decides how the number is selected (G54.1 P1 on a Fanuc, G154 P1 on a Haas for 7).
*/
function getWorkOffsetName(number) {
  return "Work offset " + number;
}

/** Returns a pose (rotation R and translation t, mapping local to parent coordinates) from an origin and a plane whose rows are the local axes. */
function getPose(origin, plane) {
  var r = plane.getRight();
  var u = plane.getUp();
  var f = plane.getForward();
  return {
    R: [[r.x, u.x, f.x], [r.y, u.y, f.y], [r.z, u.z, f.z]],
    t: [origin.x, origin.y, origin.z]
  };
}

/**
  Returns the pose of the model coordinate system in the WCS. Fusion gives the model origin in model axes, applied
  before the model plane: a model point p is at R * (p + modelOrigin) in the WCS. A setup turned 180 degrees about X
  shows it (modelOrigin (0, 0, -1.45984) puts the WCS on the face 1.45984 above the model origin).
*/
function getModelPose(origin, plane) {
  var pose = getPose(origin, plane);
  var o = pose.t;
  pose.t = [0, 1, 2].map(function (i) {
    return pose.R[i][0] * o[0] + pose.R[i][1] * o[1] + pose.R[i][2] * o[2];
  });
  return pose;
}

/** Returns the pose a * b. */
function multiplyPoses(a, b) {
  var R = [[0, 0, 0], [0, 0, 0], [0, 0, 0]];
  var t = [0, 0, 0];
  for (var i = 0; i < 3; ++i) {
    for (var j = 0; j < 3; ++j) {
      for (var k = 0; k < 3; ++k) {
        R[i][j] += a.R[i][k] * b.R[k][j];
      }
      t[i] += a.R[i][j] * b.t[j];
    }
    t[i] += a.t[i];
  }
  return {R:R, t:t};
}

/** Returns the inverse of a pose. */
function invertPose(a) {
  var R = [[0, 0, 0], [0, 0, 0], [0, 0, 0]];
  var t = [0, 0, 0];
  for (var i = 0; i < 3; ++i) {
    for (var j = 0; j < 3; ++j) {
      R[i][j] = a.R[j][i];
      t[i] -= a.R[j][i] * a.t[j];
    }
  }
  return {R:R, t:t};
}

/** Returns true if two poses are the same within the given tolerance. */
function isSamePose(a, b, tolerance) {
  for (var i = 0; i < 3; ++i) {
    if (Math.abs(a.t[i] - b.t[i]) > tolerance) {
      return false;
    }
    for (var j = 0; j < 3; ++j) {
      if (Math.abs(a.R[i][j] - b.R[i][j]) > 1e-6) {
        return false;
      }
    }
  }
  return true;
}

/** Returns the MDES transformation of a pose: a translation, or a static XYZ Euler rotation followed by the translation. */
function formatTransform(pose) {
  var R = pose.R;
  var length = function (value) {
    return mdesLengthFormat.format(value) + lengthSuffix;
  };
  var translation = length(pose.t[0]) + ", " + length(pose.t[1]) + ", " + length(pose.t[2]);
  if (isSamePose(pose, {R:[[1, 0, 0], [0, 1, 0], [0, 0, 1]], t:pose.t}, 0)) {
    var zero = length(0);
    return (translation == zero + ", " + zero + ", " + zero) ? "none" : "translate(" + translation + ")";
  }
  // R = Rz(c) * Ry(b) * Rx(a)
  var a;
  var b;
  var c;
  if (Math.abs(R[2][0]) < 1 - 1e-9) {
    b = Math.asin(-R[2][0]);
    a = Math.atan2(R[2][1], R[2][2]);
    c = Math.atan2(R[1][0], R[0][0]);
  } else {
    b = (R[2][0] < 0) ? Math.PI / 2 : -Math.PI / 2;
    a = 0;
    c = Math.atan2(-R[0][1], R[1][1]);
  }
  var angle = function (value) {
    return mdesAngleFormat.format(toDeg(value)) + "deg";
  };
  return "eulertranslation((" + angle(a) + ", " + angle(b) + ", " + angle(c) + "), XYZ, (" + translation + "))";
}

/** Returns true if the fixture attachment point of the setup is known for this work offset. */
function hasFixtureAttachment(entry) {
  // Fusion reports the fixture coordinate system (FCS) of a setup through Section.getFCSOrigin() and getFCSPlane(), as
  // Autodesk's CAMplete and VERICUT posts use it. Without a fixture attachment point the FCS is the model coordinate system.
  // A setup whose fixture has no bodies keeps its attachment point: its stock and part are placed from it.
  return !isSamePose(entry.fcs, entry.model, 1e-4);
}

function createWorkAreaAssignment() {
  var workAreaObject = {
    "@name"      : "workarea1",
    "@uuid"      : generateUID(),
    SetupMounting: []
  };
  for (var i = 0; i < workOffsets.length; ++i) {
    var entry = workOffsets[i];
    var meshSet = entry.meshes;
    if (!meshSet.stock && !meshSet.fixture) {
      continue;
    }
    // this WCS in the mesh coordinates: none for the setup's own meshes, which are in its WCS
    var wcsInMesh = multiplyPoses(meshSet.frame, invertPose(entry.model));
    var wcsInStation = hasFixtureAttachment(entry) ? invertPose(entry.fcs) : undefined; // this WCS in the fixture attachment point coordinates
    var setupObject = {
      "@name"                  : entry.setupName,
      "@uuid"                  : generateUID(),
      ConstrainedSetupComponent: []
    };
    if (meshSet.fixture) {
      var fixtureUID = generateUID();
      setupObject.ConstrainedSetupComponent.push(createConstrainedSetupComponent("Fixture", createFixtureItem(fixtureUID, meshSet), fixtureUID, entry, wcsInMesh, wcsInStation));
    }
    if (meshSet.stock) {
      var stockUID = generateUID();
      setupObject.ConstrainedSetupComponent.push(createConstrainedSetupComponent("Stock", createStockItem(stockUID, meshSet), stockUID, entry, wcsInMesh, wcsInStation));
    }
    workAreaObject.SetupMounting.push({
      "@name"     : entry.name,
      "@uuid"     : generateUID(),
      "@is_active": "true",
      Setup       : setupObject
    });
  }
  if (workAreaObject.SetupMounting.length > 0) {
    xmlObject.MDESEquipment.WorkAreaAssignment = workAreaObject;
  }
}

/** Returns a stock or fixture constrained to a work offset. Its connector is placed at the WCS origin of the work offset. */
function createConstrainedSetupComponent(key, component, connectorUID, entry, wcsInMesh, wcsInStation) {
  component.Connector["@name"] = entry.name;
  component.Connector["@transform"] = formatTransform(wcsInMesh);
  var constrainedObject = {
    "@name": component["@name"] + " " + entry.name,
    "@uuid": generateUID()
  };
  if (wcsInStation) { // the component placed in the mount station
    constrainedObject["@transform"] = formatTransform(multiplyPoses(wcsInStation, invertPose(wcsInMesh)));
  }
  constrainedObject[key] = component;
  var constraintObject = {
    "@binding_mode": "Bind",
    "@work_offset" : entry.number.toString() // Fusion's work offset number, 1 for G54
  };
  if (wcsInStation) { // distance from the mount station, else the work offset of the machine gives it
    constraintObject["@transform"] = formatTransform(wcsInStation);
  }
  constraintObject.ConnectorReference = {
    "@ref_uuid": connectorUID
  };
  constrainedObject.Constraint = constraintObject;
  return constrainedObject;
}

// Function to add quotes around a given text and escape special characters
function quote(text) {
  var result = ""; // Initialize an empty result string
  // Iterate over each character in the input text
  for (var i = 0; i < text.length; ++i) {
    var ch = text.charAt(i); // Get the current character
    // Check if the character is a backslash or a double quote
    switch (ch) {
    case "\\":
    case "\"":
      result += "\\"; // Add a backslash to escape the character
    }
    result += ch; // Add the current character to the result string
  }
  return "\"" + result + "\""; // Add double quotes around the result string and return it
}

var destStockPath = "";
var destPartPath = "";
var destFixturePath = "";

/** Copies the meshes of every setup into the mesh folder, numbered consecutively from mesh_0000.stl, each file once. */
function getMeshPaths() {
  var destinationFolder = FileSystem.getCombinedPath(containerFolder, containerName);
  var copied = {}; // mesh folder index of each file already copied
  var meshIndex = 0;
  var copyMesh = function (originPath) {
    if (!(originPath in copied)) {
      var path = FileSystem.getCombinedPath(destinationFolder, "mesh_" + ("000" + meshIndex).slice(-4) + ".stl");
      if (!FileSystem.isFile(originPath)) {
        removeContainerFolder(0); // error() ends the post at once
        error(subst(localize("The mesh file '%1' of the setup is not there."), originPath));
        return undefined;
      }
      var reason = retryFileOperation(function () {
        FileSystem.copyFile(originPath, path);
      }, fileRetryTime);
      if (reason) {
        fileError(subst(localize("Cannot copy the mesh file '%1' to '%2'"), originPath, path), reason);
        return undefined;
      }
      containerFiles.push({name:containerName + "/" + FileSystem.getFilename(path), path:path});
      copied[originPath] = (meshIndex++).toString();
    }
    return copied[originPath];
  };

  for (var i = 0; i < meshSets.length; ++i) {
    var meshSet = meshSets[i];
    if (meshSet.stock) {
      meshSet.stockIndex = copyMesh(meshSet.stock);
    }
    if (meshSet.fixture) {
      meshSet.fixtureIndex = copyMesh(meshSet.fixture);
    }
    if (meshSet.part) {
      meshSet.partIndex = copyMesh(meshSet.part);
    }
  }
}
