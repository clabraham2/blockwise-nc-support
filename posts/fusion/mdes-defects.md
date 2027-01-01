# MDES Export post (`mdes.cps`, library revision 44136): defects and fixes

This note covers Autodesk's cascading post "MDES Export" (`mdes.cps`, `$Revision: 44136`, 2024-07-29). It was checked against the MDES Equipment specification 3.2.0 and the XSD that ships with it. The fixed post is `mdes.cps` beside this file.

Revision 44136 is still the post in Autodesk's post library (checked on 2026-12-17). The library's change list has that one revision, and the file it gives is byte for byte the file the fixes started from. Every defect below is therefore still in the library post.

Two sources of evidence were used:

- A real inch milling job posted from Fusion with the stock post. It has 9 tools, one work offset (G154 P1, i.e. work offset 7), and stock, fixture and part solids.
- The stock post run under Fusion's standalone post engine (`post.exe` 5.425.0) on Autodesk's sample intermediate files. A small wrapper supplied the stock, fixture and part mesh paths.

Each output was validated against the MDES XSD with libxml2 (`lxml`).

Against the XSD, the stock post's output for the real job has 30 errors. 29 are `direction` values (`MS`, `WS`) and one is an empty `<Model/>`. Several further defects are not visible to the XSD because the data is never written, or because it is written in a structure that happens to validate but means something else.

Section numbers refer to the MDES 3.2.0 specification.

---

## 1. The setup mounting is never written

**Evidence.** `createWorkAreaAssignment()` builds a local `workAreaObject` and never attaches it to `xmlObject`. Every file therefore ends after `</Library>`, with no `WorkAreaAssignment`. Stock and fixture are never placed on the machine.

**Fix.** The post attaches a `WorkAreaAssignment` to `MDESEquipment` after the `Library`, which the XSD allows.

## 2. The mounting structure is not MDES

**Evidence**, all in `createWorkAreaAssignment()`:

- **Mangled names.** The element names `varrainedSetupComponents`, `varrainedSetupComponent` and `varraint` appear to come from a search-and-replace of `const` with `var` that also hit `Constrained...` and `Constraint`.
- **Wrapper elements MDES does not have.** `WorkAreaAssignments`, `SetupMountings` and `ReferencePoint` are not MDES elements (§3.3, §3.5, §3.6). `WorkAreaAssignment` sits directly under `MDESEquipment`, `SetupMounting` directly under `WorkAreaAssignment`, and the reference point of a `Constraint` is a `ConnectorReference` child.
- **Constraint in the wrong place.** The constraint is put inside the `Stock`/`Fixture` element. A `transform` attribute is also put on `Stock`/`Fixture`, which do not have one. In MDES the component and its `Constraint` are siblings inside a `ConstrainedSetupComponent`, with the `Constraint` after the component (§3.6, remark 1).
- **`is_active` is not an attribute.** It is written without the `@` prefix, so the builder makes it a child element. It is also a JavaScript boolean, and the bundled `json2xml` writes `true` values as an attribute with no value (`is_active`, not `is_active="true"`), which is not well-formed XML. That second problem would have appeared as soon as the mounting was attached.
- **`work_offset` is always empty.**
- **Wrong name.** The stock component is named "FixtureComponent".
- **Raw numbers in transforms.** Transform strings are built with `Number.toString()` (`"translate(" + (-cs.x).toString() + "mm, ...`). A model origin such as `(0, 1.77636e-15, -51)`, from one of Autodesk's sample files, gives `1.77636e-15mm`. The XSD `transform` pattern does not allow exponents.

**Fix.** The post writes one `SetupMounting` per work offset, with `is_active="true"`, named after the work offset ("Work offset 7"). Each holds a `Setup` with one `ConstrainedSetupComponent` for the fixture and one for the stock (with its target). Each component has a `Connector` at the origin of that work offset. Its `Constraint` has `binding_mode="Bind"`, `work_offset` set, and a `ConnectorReference` to that connector.

`work_offset` is Fusion's work offset number (`1` for G54, `7` for the first extended offset), with 0, "not set", written as 1. MDES defines `work_offset` only as a string (§3.10, example `G54`). Fusion gives the post the number and no G-code. The control decides how a number is selected, for example `G54.1 P1` on a Fanuc and `G154 P1` on a Haas, so a G-code written by the post would be wrong for some controls. Numbers in transforms go through `createFormat`. `suppressBooleanAttributes: false` is passed to `json2xml`.

## 3. Meshes are labelled millimetre whatever their real unit

**Evidence.** All `MeshGeometry` elements are written with `length_unit="millimetre"`. Fusion writes the stock, fixture and part meshes in the program unit. In the inch job, the stock mesh measures 2.0 × 1.5 × 1.5, which is the stock in inches, and the CAMplete export of the same job labels the same meshes `UNITS="INCHES"`. A reader therefore loads the solids 25.4 times too small. `onOpen()` also forces `unit = MM`, so on an inch job everything the post computes itself (tool outlines, tool sizes, positions) is converted to millimetres while the meshes stay in inches. That gives one file in two units, with conversion noise such as `D6.349999999999999` for a 0.25 in end mill.

**Fix.** The post no longer forces millimetres. Everything is written in the posting unit: `length_unit="inch"` or `"millimetre"` on every geometry (meshes, holder and cutter outlines), and `in` or `mm` on every length (tool parameters, connector offsets, transforms). Values stay as entered in Fusion, for example `0.25in` for a 0.25 in end mill.

## 4. The target (part) is not exported

**Evidence.** `getMeshPaths()` reads `autodeskcam:part-path` but never copies it. `Stock/Target` is always `EmptyGeometry`.

**Fix.** The part mesh is copied into the mesh folder and written as the stock's `Target` (`MeshGeometry`). `EmptyGeometry` is kept only when Fusion supplies no part.

## 5. Tools carry no tool number and are not in a magazine

**Evidence.** No `MagazineAssignment`, `ToolMounting` or `Tool` element is written, and no `tool_number` or `nc_tool_id`. The tool number survives only inside the `ToolAssembly` UUID: `"000000" + number.toString(16) + "-0000-..."`. For tool numbers above 255 that first group has 9 characters, which is not a valid UUID (XSD pattern `[0-9a-f]{8}-...`). The UUID is also the same in every file and for every copy of a tool, while §3 asks for a new UUID per copy.

**Fix.**

- A `MagazineAssignment` holds one `ToolMounting` per tool. Each has a `Tool` with `tool_number`, and a `ConstrainedToolComponent` holding the `ToolAssembly`.
- The `ToolAssembly` gets a generated UUID and `nc_tool_id="<tool number>"`. `nc_tool_number` is deprecated.
- A tool numbered 0 is taken as one the controller calls by name, as some controllers do. Its `nc_tool_id` (a string in the schema) is the tool's description, and its `ToolMounting` is named after it. Its `Tool` has no `tool_number`, which the schema types as a number. Without a description, the name from type and diameter is used, and the post warns: `A tool has number 0 and no description. Its ID is the name 'flat end mill D6mm'.` Fusion's tool table (`getToolTable()`) keeps one tool per number, so it holds only the first tool numbered 0: a job posted from Fusion with every tool numbered 0 gave a magazine with the probe alone. The tools numbered 0 are therefore taken from the operations (`getSection(i).getTool()`), one per name in the order of first use, where the first of them stands in the table. Operations that use different tools under one name get a warning, and the first is written.
- Each tool is written once, in the magazine, and not in the library (see defect 11).
- `station_name` (the pocket) is not written. The post API offers no pocket assignment.

## 6. Version and enumeration values from MDES 1.1.0

**Evidence.**

- `version="1.1.0"`.
- Connector `direction="MS"` / `"WS"`. These were renamed `MachineSide` / `WorkpieceSide` in 3.0.0 (§3.10, remarks 4 and 5), and the XSD rejects the old values. They account for 29 of the 30 XSD errors on the real job.
- Every tool connector is `WS`, including the holder's spindle-side connector and the cutter's shank connector, which face the machine.
- The code also carries an empty `Connectors: []` on each assembly. It produces no output.

**Fix.**

- `version="3.2.0"`.
- `MachineSide` for the stock and fixture connectors, for the holder's top connector (`PositiveExtentZ`) and for the cutter's shank connector.
- `WorkpieceSide` for the holder's nose connector (`NegativeExtentZ`).
- The empty array is removed.

## 7. Only one work offset is kept, and it is applied with the wrong meaning

**Evidence.**

- `onSection()` overwrites a single global `cs` with `currentSection.getModelOrigin()`. Only the last section's value survives, so a program with several work offsets is written as one.
- The value is then used as `translate(-cs)` on the meshes.
- `getModelOrigin()` is the position of the model origin in the WCS. Fusion's meshes are already in the WCS frame: in the inch job the stock mesh spans z 0 to 1.5, and the program faces at Z1.4648 with the WCS at the stock bottom. Autodesk's VERICUT post places the same meshes with an identity matrix and the program zero at their origin.
- So whenever the WCS is not at the model origin, the translation displaces the solids by the model-origin offset.
- The fixture attachment point (`Section.getFCSOrigin()` / `getFCSPlane()`) is not read at all.

**Fix.**

- The post keeps one entry per distinct work offset, from the first section that uses it: model origin and plane, FCS origin and plane, and setup name (from `job-description`).
- Each setup's own meshes are used and are in that setup's WCS (see defect 12). Only when Fusion gives no per-setup meshes are the first setup's meshes reused, in the first setup's WCS.
- For each work offset, the connector is placed at that WCS origin in mesh coordinates. The pose is computed through the model coordinate system, and rotation is included when a work offset is turned relative to the model.
- **The model origin is applied before the model plane.** Fusion gives `getModelOrigin()` in model axes, so a model point p is at R·(p + modelOrigin) in the WCS, where R is the model plane. Evidence: a second setup turned 180° about X reports `modelOrigin` (0, 0, −1.45984 in). Read this way, its WCS sits on the face that was the part's top in the first setup, and the raw stock mesh maps to exactly the stock box Fusion reports for that setup (z −0.0402 to 1.4598 in). Read as R·p + modelOrigin, the WCS would sit below the stock. Setups that are not turned relative to the model give the same result either way.
- When the setup has a fixture attachment point (see "Fixture attachment point" below), the `Constraint` `transform` is the WCS pose in the fixture coordinate system. The resulting placement is also stored on the `ConstrainedSetupComponent`, as §3.6 asks.
- **Rotations.** Pure translations are written as `translate(...)`. A rotated pose is written as `eulertranslation((a, b, c), XYZ, (x, y, z))`, with `R = Rz(c)·Ry(b)·Rx(a)` (static axes) applied before the translation. The specification does not say whether `XYZ` means static or rotating axes. A reader that reads it the other way would agree only for rotations about one axis.

## 8. Unformatted numbers in tool names

**Evidence.** A tool without a description is named from its diameter in raw floating point, for example `flat end mill D6.349999999999999`. Assemblies and holders get " Holder" and " Adapter" appended to the tool name.

**Fix.** The diameter goes through `createFormat` and gets the posting unit (`flat end mill D0.25in` on an inch job). The assembly carries the tool name, and the holder carries the holder description from the tool library.

## 9. Tool without a holder writes an empty `Model`

**Evidence.** If a tool has no holder, the `AdaptiveItem` is still written with `<Model/>`. A `Model` needs a geometry and a `Material`, so the file fails the XSD. In the real job this happens for the face mill.

**Fix.** Without a holder, the cutter is the only node of the assembly. No `AdaptiveItem` is written. The post warns for each such tool, since it goes into the magazine as the cutter alone: `Tool 15 (face mill D1.9685in) has no holder.`

## 10. Cutter outlines are broken where they are split

**Evidence.** The cutter profile is split at the flute length into `CuttingModel` and `NonCuttingModel`.

- **First segment lost.** The non-cutting contour writes only end points, so it starts at the end of its first segment, not at the split point. In the real job, three of nine tools lose that segment:
  - a chamfer cutter: the cutting outline ends at (1.4859, 1.4732) and the non-cutting one starts at (1.5875, 1.5748);
  - a face mill: (24.9999, 10) to (22.5, 10);
  - a probe: (0.35, 2) to (0.35, 13.2).
- **Order lost.** The non-cutting contour is grouped by element type (`reduce` by key), so every `Point2D` comes before every `Arc2D`. Any non-cutting outline with an arc is scrambled.
- **Contours left open.** Neither contour returns to the axis.
- **Can stop the post.** The skip conditions index `NonCuttingModel[g + 1]` and `CuttingModel[g - 1]`. These are undefined when a part has a single entity, and that stops the post with a script error.
- **A ring of no thickness at a step.** A line that ends exactly at the flute length was still split there, which left a segment of no length in the other part, and a flat step lying on the flute length always went to the non-cutting part. So where the shank is narrower than the cutter, the non-cutting outline ran from the axis out to the cutter's radius and back to the shank's: on the real job's face mill (0, 10) (25, 10) (22.5, 10) and up. Where the shank is wider, the cutting outline got the same ring at the shank's radius.
- **A cone that is not there, above a neck.** For a slot mill whose neck is thinner than its shank, Fusion's profile steps out to the shank's radius at the top of the cutter and back in to the neck, on one height: for a 2.362 mm slot mill with a 1.194 mm neck and a 3.175 mm shank, (1.181, 0.635) to (1.587, 0.635), then to (0.597, 0.635), then up the neck. Split at that height, the step out went to the non-cutting part and the step back to the cutting part. The non-cutting outline was (0, 0.635) (1.181, 0.635) (1.587, 0.635) (0.597, 4.216) and up: a cone from the shank's radius at the top of the cutter down to the neck's at its top, wider than the cutter itself, where the tool has a neck of 0.597 mm radius.

**Fix.**

- Both contours run from the axis, through the profile in order, and back to the axis. The non-cutting one starts at the split point.
- Consecutive duplicate points are dropped.
- If a part is empty, that model is written as `EmptyGeometry`.
- A line that only touches the flute length with one end stays whole, in the part it lies in. A flat step on the flute length goes to the part whose outline it does not double back in: the cutting part where it runs towards the axis (the top of a cutter wider than its shank), the non-cutting part where it runs away from it (the bottom of a wider shank). The face mill's non-cutting outline is now (0, 10) (22.5, 10) and up; its cutting outline is unchanged.
- Two flat lines of the profile that follow each other on one height in opposite directions, a step out and back, are joined into one line before the split: the line from the cutter to the neck. No other line is changed. The slot mill's non-cutting outline is now (0, 0.635) (0.597, 0.635) (0.597, 4.216) and up.

## 11. Library structure and mesh references

**Evidence.**

- **Two root folders.** The library is written with two sibling root folders. §3.2 asks for a single root folder.
- **Items in use are in the library.** The stock, fixture and every tool are written only in the library. §3.2 describes the library as the place for items not currently in use on the machine as the setup or tool. A reader therefore sees a job with no stock, fixture or tool on the machine. This follows from defects 1 and 5: nothing is mounted.
- **Dangling mesh references.** `Stock` and `Fixture` are written even when Fusion exported no mesh. On Autodesk's sample intermediate files, which have none, the file refers to `mesh_folder_index` 0 and 1 while the mesh folder is empty.
- **Fixed indices.** The indices are always 0 and 1. A fixture without a stock therefore refers to `mesh_0001.stl` with no `mesh_0000.stl`, while §3.9 numbers the meshes consecutively.

**Fix.**

- Mounted items are written only where they are mounted: each stock (with its target) and fixture inside its `SetupMounting`, each tool inside its `ToolMounting`. Writing a second copy in the library would leave a reader unable to tell whether it is the same item or a spare, since the copies have different UUIDs and no link.
- The library keeps the single root folder that the schema requires. With every item mounted, that folder is empty.
- `Stock` and `Fixture` are written only when their mesh exists.
- Meshes are numbered consecutively in the order stock, fixture, part.
- `original_path` gives the source file name.

## 12. Only the first setup's stock, fixture and part are exported

**Evidence.**

- **Fusion exports a set per setup.** When a program with two setups is posted, Fusion writes `stock_1.stl`, `fixture_1.stl` and `part_1.stl` for the first setup, and `stock_2.stl`, `fixture_2.stl` and `part_2.stl` for the second. In the real job, the second setup's fixture is a different fixture, an air vise instead of the first setup's vise.
- **The post reads only the first set.** It reads only the global parameters `autodeskcam:stock-path`, `fixture-path` and `part-path`, which always hold the first setup's files.
- **The other sets are readable.** Inside a setup's sections, `hasParameter()` / `getParameter()` with the same names return that setup's own files. Fusion sends them as `fusion360:stock-path` and so on, just before the setup's first section.
- **Each set is in its own setup's WCS.** The second setup's stock and part meshes span exactly the stock and part boxes Fusion reports for that setup (z −0.0402 to 1.4598 in and z 0 to 1.2598 in).

**Fix.**

- The post reads each setup's meshes from its sections, and writes one mounting per setup and work offset with that setup's stock, target and fixture, in that setup's WCS.
- Each distinct file is copied once into the mesh folder, and is referenced from the mountings that use it.
- When Fusion gives no per-setup meshes, the first setup's meshes are reused, placed through the model coordinate system.
- **A setup is known by its name.** When an NC program orders its tool changes across setups, the operations go back and forth between them, and Fusion sends the setup's `job-description` again each time it comes back. The post first counted those messages as setups, so a program of two setups alternating eight times was written with eight mountings, four copies of each setup's equipment. The post now keys a mounting on the setup's name and work offset, so each setup is written once. Two different setups with the same name and the same work offset would be written as one; Fusion gives the post no other identity for a setup.

## 13. The output is not an MDES container, and a cascading run writes no file

**Evidence.**

- **Not a container.** The post writes a loose `<name>.xml` with a folder `<name>` of meshes beside it. §2.2 defines an MDES file as a zip container with the ending `.mdes`, holding the XML file at its top level and the mesh folder named as the XML file without its ending. The two loose pieces also have to be moved together by hand.
- **Nothing when cascaded.** The post declares `CAPABILITY_CASCADING`, but a cascading post has no output file of its own: `getOutputPath()` returns an empty string, and what the post writes with `write()` is not kept. Run with `post.exe --cascade mdes.cps` after another post, the stock post finishes with "Cascading post processing completed successfully" and leaves no XML file. `getCascadingPath()`, which the stock post reads into a variable it never uses, is the path of the other post's output.

**Fix.** The post writes one file, `<name>.mdes`, run directly or as a cascading post.

- `extension` is `mdes`.
- Run directly, the container is the post's output file. Run as a cascading post (`getOutputPath()` is empty), it is the file named as the other post's output, from `getCascadingPath()`, with the ending `.mdes`: `07081.mdes` beside `07081.nc`. If that would be the other post's output itself, the post stops with an error and writes nothing.
- `onClose()` writes `<name>.xml` and the mesh folder `<name>` into a folder `<name>.mdes-contents` beside the container.
- `onTerminate()` zips that folder's contents into the container with `ZipFile.zipTo()` and removes the folder. Run directly, it cannot be done in `onClose()`: the engine still holds the output file open there, and `zipTo()` fails with "Failed to compress folder".
- The contents folder is beside the container because `FileSystem.getTemporaryFile()` is disabled from security level 1000 up, while the output folder may be written at every level.
- **A file another program holds open.** Reported from a posting to a folder on a cloud drive: the post stopped with "sharing violation" at the copy of a mesh, and left the contents folder. A program that watches the output folder, such as the sync of a cloud drive or a virus scanner, opens each new file there for a moment, and a file operation that meets it fails: `copyFile()` with "sharing violation", `zipTo()` with "Failed to compress folder", sometimes leaving a part of the container. `removeFolderRecursive()` leaves the folder and reports nothing, so what an earlier posting left there would go into the next container. The post now tries each file operation again for up to 10 seconds. After that it stops with an error that names the file, and leaves no part of a container. It removes the contents folder before it stops, because `error()` ends the post at once, with no `finally` block and no `onTerminate()` run after it. A file still held open stays, and the next posting removes it or stops with an error. When the container is written and only the contents folder cannot be removed, the post warns.
- **macOS.** Reported from macOS: the zipping does not work there, so no container is written. It was not reproduced, for lack of a Mac. `ZipFile.zipTo()` is the engine's one call that zips, and the one post of Autodesk's that uses it, the Excel setup sheet, stops on every platform but Windows. Where `getPlatform()` is not `WIN32`, the post no longer calls it and writes the zip file itself: the files it noted as it wrote them (the engine lists no folder), read with `BinaryFile.loadBinary()`, each entry stored, not compressed, with its CRC-32, and the whole written with `BinaryFile.saveBinary()`. The container is then as large as its files. `loadBinary()` fails on a file of 16 MiB (16,777,216 bytes) or more, and the engine gives no other way to read a file. With such a file among them, the post has the zip program of macOS write the container: `/usr/bin/zip -r -q -X -D`, run in the contents folder, writes a file beside that folder, which the post then moves to the container's path. The program is given no path that depends on the output file, so no name has to be quoted for it. If it writes no file, the post stops with an error that says so. On Windows nothing changes.

## 14. Holders include what is above the gauge line

**Evidence.**

- **Fusion's holder profile goes past the gauge line.** In the real job, the shell mill holder "CT40 SHELL MILL HOLDER, 3/4" PILOT DIAMETER X 2" GAGE LENGTH" is written 4.6843 in tall. Its flange ends at 1.9973 in with a radius of 0.875 in, the 1.750 in gauge diameter of a CAT40 taper; the taper and the pull stud run on above it. The other holders end in short stubs above their flange.
- **The holder hangs from its top.** The holder's machine-side connector is at `PositiveExtentZ`, the top of the outline, where the spindle holds it. A reader that places the tool there draws it lower by everything above the gauge line: the shell mill and its holder by 2.69 in.

**Fix.**

- The holder outline is cut at the gauge line: the assembly gauge length (`Tool.getAssemblyGaugeLength()`, tool tip to gauge line) less the length of the tool below the holder (`tool.bodyLength`). A section that crosses the gauge line ends there, at its radius at that height, and the outline closes on the axis.
- When Fusion gives no gauge length (the sample intermediate files give 0), or one at or above the top of the holder, the whole profile is written as before.

---

## Not defects of the post

- **The `.failed` file.** Posting from Fusion left `<name>.xml.failed` ("Failed to post data") although the XML was complete. Fusion's log shows two `post.exe` calls for each post: the first returns 0 and the second returns 1. The same pattern, and the same one-line `.failed` file, occur in the same session for Autodesk's CAMplete post and for other posts on the same machine. Run under `post.exe` directly, the stock and fixed MDES posts both finish with exit code 0. The cause is on the Fusion side and was not found.
- **`station_name` is not written.** It is optional (§3.5), and the post API exposes no mount-station name.
- **Milling only.** The post stops on non-milling operations. That is the design of the post and is unchanged.

## Change beyond the defects

Cutters whose Fusion type has an MDES parametric type, and whose shaft has no segments, are written as `ParametricCuttingTool` with ISO parameters:

| Fusion tool type | MDES tool type |
|---|---|
| flat end mill, bull nose end mill (no taper) | `CentreCuttingEndMill` |
| ball end mill | `BallNosedEndMill` |
| drill | `TwistDrill` |
| spot drill | `SpotDrill` |
| reamer | `CylindricalReamer` |

The parameters are `CuttingDiameter`, `DepthOfCutMaximum` or `UsableLength` (flute length), `OverallLength`, `ProtrudingLength` (length below the holder), `ShankDiameter`, and also `CornerRadius`, `ProfileRadius` or `PointAngle` where they apply. The connector sits at `PositiveExtentZ`, moved down by the length inside the holder.

**Shaft segments.** In Fusion a tool's shaft can be given in segments: a neck above the flutes, a taper up to the shank (`tool.shaft`, with `hasSections()`, `getNumberOfSections()`, `getDiameter(i)` and `getLength(i)`; the first section gives the diameter the shaft starts at, each next one the diameter it reaches over its length). In one manufacturer's end mill library for Fusion, 10,793 of 12,504 tools have them. A parametric tool has one `ShankDiameter` and no place for them, and the post wrote such a tool as parametric all the same, so the segments were lost: a 1.5748 mm end mill with a 1.537 mm neck 5.56 mm long and a cone up to its 3.175 mm shank was written with `ShankDiameter` 3.175 mm alone, and a reader draws and checks the shank's full diameter from the top of the flutes. `Tool.getCutterProfile()` includes the segments, so a tool whose shaft has them is now written as its outline, whatever its type. An outline states no tool type, and a reader can tell a ball or a bull nose from the tip but not an end mill from a reamer, so for the five types of the table the post names the type in a `CustomAttribute` on the tool's `Tool`, `key="blockwise.tool.type"`, which Blockwise NC reads: `endmill`, `bullmill`, `ballmill`, `drill`, `spotdrill` or `reamer`, the type it reads from the parametric tool. Another reader ignores the entry. A tool without segments is written as before. So is a tool with segments whose outline lacks a part, because nothing of it is above the flutes below the holder: the segments are not in that outline either, and a reader may not draw a tool with an empty part.

**Outline decimals.** A reader takes an outline tool's cutting diameter as twice a radius of the outline. With three decimals in millimetres (four in inches), a 1.397 mm end mill's radius 0.6985 was written 0.699, and its diameter read 1.398. The points of a cutter's outline are now written with five decimals in millimetres and six in inches, so the diameter read is the one a parametric tool states. Holder outlines are unchanged.

All other tools keep the revolved outline (`ModelCuttingTool`), with the connector at `PositiveExtentZ` and no offset. `Tool.getCutterProfile()` gives only the part of the tool below the holder: on every tool of the 60 sample files and of the real job, the profile's height is `tool.bodyLength`, whatever `tool.overallLength` is (a chamfer mill 1.5 in long with 0.5 in below the holder has a 0.5 in profile). The top of the outline is therefore already where the holder ends. `process_types` and `flute_count` are written on both kinds.

The stock, target and fixture each get their own color, so a reader that shows the file's colors can tell them apart. The stock post wrote all three in nearly the same gray. Fusion passes no color or appearance to a post, so every color is a fixed value, kept in one table in the post (`mdesColors`): the colors Blockwise NC's backplot shows these bodies in on VS Code's default dark theme, so a file looks the same there with or without the file's colors.

| Item | `color` |
|---|---|
| stock | `209,134,22,77` (see-through orange; alpha 77 of 255 is 30%, so the target shows through) |
| target | `137,209,133,255` (green) |
| fixture | `157,157,157,255` (gray) |

A probe is written with a red ball and a near-white stem, so a reader that shows the file's colors draws it as a probe and not as a cutter. The stock post splits every cutter profile at the flute length and writes the two parts in nearly the same yellow, so the ball of a probe cannot be told from its stem.

- **Split.** A probe's profile (`tool.type == TOOL_PROBE`) is split at the top of its ball: the corner where the ball meets the stem, at the height of the ball's radius (`tool.diameter / 2`). The ball is the `CuttingModel` and the stem is the `NonCuttingModel`. The split falls between two shapes of the profile and cuts none.
- **Fallback.** Where the profile has no corner at that height, the probe is split at the flute length, as other tools are. It keeps the probe colors.
- **Other tools** are split as before. The cutting part is gold and the rest light gray, so the flutes can be told from the shank. A parametric tool has one `Material`, so it is written in the cutting part's color.

| Item | `color` |
|---|---|
| probe ball | `241,76,76,255` (red) |
| probe stem | `229,229,229,255` (near white) |
| cutting part of any other tool, and a parametric tool | `204,167,0,255` (gold) |
| rest of any other tool | `204,204,204,255` (light gray) |
| holder | `154,154,154,255` (mid gray) |

## Fixture attachment point

The post reads the setup's fixture attachment point through `Section.getFCSOrigin()` and `Section.getFCSPlane()`, the fixture coordinate system, expressed in the section's WCS. These are the calls Autodesk's CAMplete post uses for its "Use fixture attachment point" option. Autodesk's VERICUT and NC-SIMUL posts use the same calls.

Confirmed from Fusion: with the attachment point selected as a coordinate system on the vise base, `getFCSOrigin()` returned (0, 0, −3.98218 in), exactly the base of the exported fixture mesh. With the selection cleared, or set to a point, the FCS equals the model coordinate system. The post therefore treats the attachment point as set whenever the FCS differs from the model coordinate system, whether or not the fixture has bodies: a setup with only stock and part keeps the distance from its attachment point. (An earlier revision also required a fixture mesh, which dropped the attachment point of a setup whose fixture had no bodies selected.) Otherwise the mounting is written without a distance: the `Constraint` has `binding_mode="Bind"` and `work_offset`, and no `transform`, so the work offset on the machine supplies the position.

## Checked

- **Engine.** Fusion's `post.exe` 5.425.0, run on all 60 milling and probing sample intermediate files that ship with Autodesk's post processor extension for VS Code.
- **Real meshes.** A wrapper supplied the stock, fixture and part meshes of the real job.
- **Synthetic cases.** A second wrapper injected a second work offset (model turned 90° and moved), a fixture attachment point on the first, and an inch program.
- **Result.** All runs exit 0, and every output validates against the MDES 3.2.0 XSD. The injected cases give the transforms computed by hand.
- **Container.** Each of the 60 runs gives one `.mdes` zip with the XML file alone at its top level, and that XML validates. With the real job's meshes supplied, the zip also holds `<name>/mesh_0000.stl` to `mesh_0002.stl`, byte for byte the source files, and no contents folder is left behind.
- **Cascading.** Run with `--cascade` after another post, with the real job's meshes supplied, the post writes the same container beside that post's output, replaces an older `.mdes` of the same name, and leaves the other post's output as it was.
- **Tool number 0.** A wrapper gave the first two tools of each sample number 0, and the second no description, for every sample the post accepts (75, mill-turn included). Each output validates, with `nc_tool_id` and the mounting name set to the description or the generated name, and no `tool_number`. Without the wrapper the outputs are byte for byte those of the post before this change. With the tool table cut to one tool numbered 0, as Fusion's is, the post before taking the tools from the operations wrote only the first of them; it now gives the same outputs as with the whole table. Given one description for two different tools numbered 0, it writes one and warns.
- **Setups that alternate.** A wrapper gave the sections of a sample two setups with their own meshes and sent the setup's name each time the operations moved to the other one. With the setups alternating, the post before this change wrote one mounting per change (four for two setups); it now writes two, with the same output as when each setup's operations run together, and that output validates. With each setup's operations together, the outputs before and after are byte for byte the same, as are those of the 59 milling and probing samples.
- **Gauge line.** The 59 milling and probing samples give no assembly gauge length, and their outputs are byte for byte those before the holder is cut. A wrapper gave the default holder of a sample (29 mm tall) a gauge line at 24 mm (on a step), at 27 mm (inside a sloped section: radius 20.4 mm there), and at 0, 29 and 35 mm (the whole holder is written). Each output validates.
- **Files held open.** Engine 5.447.0. A second process held one file open, or opened each new file in the contents folder as a sync does. Held for a few seconds, in turn: a source mesh, a file in a contents folder left by an earlier posting, an older `.mdes` of the same name (cascading), and the new contents files. Each posting waits and then writes the complete container, with nothing of the earlier posting in it, and leaves no contents folder. Held past the 10 seconds: each posting stops with the error that names the file and leaves no part of a container, an older `.mdes` stays as it was, and a contents folder that cannot be removed after the container is written gives the warning. The post before this change stopped at once in each case, left the contents folder, and in one run left a `.mdes` with one mesh in it. With nothing held, the 60 samples and the runs with meshes, direct and cascading, are byte for byte those before.
- **Shaft segments.** Engine 5.447.0. None of Autodesk's sample files has a tool with shaft segments, so the post was run, before and after this change, on 712 intermediate files of real jobs. It accepts 144 of them, before and after alike (the others have turning operations, or cannot be loaded by this engine). All 144 outputs validate. Of their 374 tools, 58 parametric tools with shaft segments are now outlines with a type entry (42 flat end mills, 6 bull nose, 2 ball, 6 drills, 2 spot drills; no reamer with segments was among them), and 8 slot mills lose the false cone. No other tool changes form. Read with Blockwise NC's MDES reader before and after: each of the 58 has the same type, cutting diameter, corner radius and length as the parametric tool it was, is drawn, and is nowhere wider than before; every other tool reads as before, 38 of them with a diameter nearer to Fusion's from the added decimals, by at most the old rounding. Autodesk's 75 accepted samples give the same output as before apart from those decimals, in 8 files. A first form of the slot mill fix joined every run of flat lines on one height: a disc cutter with nothing above its flutes then got an empty non-cutting part, which Blockwise NC does not draw, so only a step out and back is joined. A wrapper emptied the non-cutting part of one end mill with segments and the cutting part of another: both are written as the parametric tools they were, with no type entry, the output validates, and the other tools of the job are unchanged.
- **macOS zip.** Engine 5.447.0 on Windows. Nothing was run on macOS: the post's own zip writer was run on Windows by forcing the platform test, so that it works on a Mac is not shown. The 60 samples, without meshes and with three meshes supplied, each give a container that Python's `zipfile` reads and checks, with the same entry names as the container `zipTo()` writes and every file in it byte for byte the same; Windows' `Expand-Archive` unpacks one. An output name with a space, an umlaut, Japanese characters and an emoji gives entries of that name, marked UTF-8. Run as a cascading post, the writer replaces an older `.mdes`, as `zipTo()` does. A mesh of 16,777,215 bytes is written; `loadBinary()` fails from 16,777,216 on, and `saveBinary()` wrote 400 MB. With a mesh of 16,777,216 bytes and Windows' `tar` put in place of the zip program, the program's file becomes the container and nothing else is left; with no such program, the post stops with the error and leaves no container and no contents folder. `/usr/bin/zip` itself was not run. On Windows the 60 samples, and the runs with meshes, hold byte for byte the files they held before.
- **Container from Fusion.** The real job was posted from Fusion twice: with the post selected directly, and with it as the cascading post of a Haas post. Each gives `07081.mdes` with the XML file and the three meshes, and the cascading run leaves `07081.nc` beside it. The XML validates, the attachment point distance is the one of the earlier posts, and the stock, target and fixture carry their colours.

- **Real Fusion posts.** Three jobs were posted from Fusion, each with a Dump post beside it: one setup with a fixture attachment point, the same setup without one, and two setups (the second flipped 180° about X) with an attachment point each. Every output validates.
  - The attachment point distances match the dumps.
  - The two-setup job confirmed that each setup's meshes are in that setup's WCS.
  - That job also showed the model-origin convention described under defect 7.

Not checked:

- the rotation of a turned fixture coordinate system: every FCS seen so far was aligned with its WCS;
- a real cloud drive: the held files were made by a second process on a local disk, so whether 10 seconds is enough there is not known;
- a held XML file and a folder that cannot be made: neither was produced in a test;
- how a reader interprets `eulertranslation`.
