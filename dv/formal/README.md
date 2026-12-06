# Running formal verification with JasperGold

## Open JasperGold

Start MobaXterm with its X server running. Open a local terminal and connect to C2S2 with X11 forwarding enabled. Replace `netID` with your Cornell NetID.

```bash
ssh -X netID@c2s2-dev2.ece.cornell.edu
```

On C2S2, load the lab environment and change to the directory containing `run.tcl`. The example below uses the RenameTable checkout.

```bash
source ~/setup-c2s2.sh
cd ~/c2s2-rename-table/dv/formal/rename_table
jaspergold -fpv -proj "jgproject_gui_$(date +%Y%m%d_%H%M%S)" -tcl run.tcl
```

The GUI launch runs the functional checks by default. If Jasper reports a display error, run `echo "$DISPLAY"` in the C2S2 shell. A value such as `localhost:10.0` indicates that SSH set up X11 forwarding.

## Switch proof modes in the GUI

Run the reset checks in the JasperGold Tcl console.

```tcl
set check_reset 1
source run.tcl
```

Run the functional checks from the initialized design.

```tcl
set check_reset 0
source run.tcl
```

Each rerun replaces the current session's proof results. Launch two GUI sessions with different project directories to keep both results open.
