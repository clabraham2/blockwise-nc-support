# Machines

Machines to use in Blockwise NC. There are none here yet.

## Layout

Each machine is a folder of its own, holding a `machine.json` with its model and macros beside it:

```
machines/
  <machine>/
    machine.json    the machine: its axes, travels, rates and codes
    model/          its model files, when it has a model
    macros/         its macro programs, when it has any
```

- `machine.json` names its model and macros folders relative to itself, inside its own folder.
- Each machine has an `id` of its own. A machine built into Blockwise NC keeps its id, so a machine here cannot reuse it.
- The machine's notes say where its numbers came from and whether it was checked against the real machine.

## Using them

In desktop VS Code:

1. Clone this repository.
2. In Blockwise NC, open the Machines dialog, choose **Add Folder…** and pick this `machines` folder.
3. Mark the folder **Read-only** to use its machines as they are. Duplicate one to change it.

Pull the repository to get new and changed machines.

## Check a machine before you rely on it

Cycle times and clearance checks are only as good as the machine's numbers. Compare its travels, rates and codes with your own machine, and prove out every program on the machine itself.

## Asking for a machine

Ask in [Discussions](https://github.com/clabraham2/blockwise-nc-support/discussions) and name the builder, model and control. Machines from other people are not taken yet, because the terms for sharing them are still to be settled. Please do not post a machine builder's CAD files or a supplier's macros.
