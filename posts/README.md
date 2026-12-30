# Posts

CAM posts that write the MDES file Blockwise NC reads. Blockwise NC takes a program's tools, holders, stock, fixtures and setups from the MDES file beside it: `part.mdes` for `part.nc`.

## Fusion: MDES Export

[`fusion/mdes.cps`](fusion/mdes.cps) is Autodesk's library post "MDES Export" (revision 44136, still the one in Autodesk's post library on 2026-12-17), changed to write MDES Equipment 3.2.0. The files the library post writes fail the MDES 3.2.0 schema and leave out the setup mountings and the tool numbers. [`fusion/mdes-defects.md`](fusion/mdes-defects.md) gives each defect with its evidence and its fix, and what was tested.

### What it writes

One `.mdes` file for each NC program, with:

- each tool in the magazine under its tool number, with its holder;
- one mounting for each setup and work offset, with that setup's stock, finished part and fixture;
- the distance from the fixture attachment point, when the setup has one;
- every length in the unit of the program, inch or millimetre.

It writes milling operations only, and stops with an error on any other operation.

### Get it

1. Open [`fusion/mdes.cps`](fusion/mdes.cps) and choose **Download raw file**. Or clone this repository.
2. In Fusion, in the Manufacture workspace, open **Manage > Post Library**.
3. Select the **Local** folder, choose **Import** and pick `mdes.cps`.

Download the file again to get a later version. Its changes are in this folder's history.

### Use it

Run it as the cascading post of your machine's post, so that each posting writes the MDES file beside the program:

1. In the NC Program dialog, keep your machine's post as the post.
2. Turn on the cascading post and choose **MDES Export** for it.
3. Post. Fusion writes the program, and the post writes the MDES file beside it with the same name: `1001.mdes` beside `1001.nc`.

You can also choose MDES Export as the post itself. It then writes only the `.mdes` file. Give that file the name of the program and put it in the program's folder.

Open the program in Blockwise NC. **Show MDES Report** lists what the file holds. In a browser, open the program's folder, not the program alone, so that Blockwise NC can read the file beside it.

### Good to know

- **"Failed to post data".** Fusion can show this message and leave a `.mdes.failed` file although the `.mdes` file is complete. The cause is in Fusion and is not known. Other posts on the same computer showed the same.
- **A folder that is synced or scanned.** The sync of a cloud drive or a virus scanner can hold a new file open for a moment. The post waits for it, up to 10 seconds. If it stops with "Another program may have it open", post again, or post to a folder that is not synced.
- **A tool with a neck or a taper above the flutes** (shaft segments in Fusion's tool library) is written with them, so the neck is drawn and checked at its real diameter. The file states the tool as its outline, and names its type for Blockwise NC.
- **A tool without a holder** is written as the cutter alone, and the post warns for each one.
- **A tool numbered 0** is written as a tool the control calls by name. Its name is the tool's description.
- **The stock, finished part and fixture** are the ones the Fusion setup states. A setup without a fixture is written without one.
- **The work offset** is written as Fusion's number, 1 for G54. With a fixture attachment point, the file gives the distance from it to the work offset. Without one, the work offset on the machine gives the position.

### Check the file before you rely on it

The post was tested on Autodesk's sample files and on jobs posted from Fusion. Your jobs can differ. Compare the tools and the setup that Blockwise NC shows with the job in Fusion, and prove out every program on the machine itself.

### Problems

[Report a bug](https://github.com/clabraham2/blockwise-nc-support/issues/new?template=bug_report.yml) and say that it is about the MDES post. This repository is public, so attach only files you are free to share.

The post is a changed copy of Autodesk's post and keeps Autodesk's copyright notice. MDES is a registered trademark of ModuleWorks GmbH.
