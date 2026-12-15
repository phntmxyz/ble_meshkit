# BLE Mesh Kit

A standalone **Bluetooth Mesh** example app for the production mesh implementation in [`ble_meshkit`](../packages/ble_meshkit/README.md).
It uses standard **PB-GATT** provisioning and the **Mesh Proxy GATT** bearer.

**Related documents**

- [Mesh implementation](../packages/ble_meshkit/README.md) describes the production protocol stack.
- [IV Update and sequence ownership](../packages/ble_meshkit/doc/architecture/iv_update.md) explains state transitions, timing, retained transmit epochs, persistence, and replay protection.

## Run

From the repository root:

```sh
cd ble_meshkit/example
puro flutter pub get
puro flutter run --release -d macos
```

For macOS debugging, run `lib/main.dart` from the IDE or use:

```sh
puro flutter run -d macos
```

For a physical Android or iOS device, use its ID from `puro flutter devices`:

```sh
puro flutter run --release -d <device-id>
```

On iOS and macOS, connecting a Mesh Proxy after provisioning needs the characteristic discovery fix of `flutter_blue_max_darwin` 6.1.0, which `flutter_blue_max` 2.1.0 brings in.

Enable Bluetooth and grant the operating system's Bluetooth permissions.
Android 11 and earlier can also require location permission and enabled location services for scanning.
For iOS deployment, select your own signing team in Xcode if your device requires signing.
No development team is committed to this example.

The app has a separate application ID and its own preferences, so it does not share any other app's network or keys.
Keep using the same app installation to test persistence across restarts.
Release builds request Bluetooth permissions and the legacy Android BLE location permissions only; no Internet or local-network permission is declared.
macOS Debug/Profile builds additionally declare `com.apple.security.network.server` so the Dart VM service can accept local debugger connections.
Without this entitlement, an IDE debug launch can remain paused before `main` and show a black window because the debugger cannot connect.

## First standard node

1. Open **Discover**, scan, and provision a device advertising **PB-GATT**. Keep **Automatic** for the next unused primary address, or choose **Manual** and enter a decimal or `0x` hexadecimal address.
2. Once the device reported its capabilities, the **Provisioning method** dialog offers the authentication methods the device supports, see [OOB authentication](#oob-authentication).
   The provisioning timeout runs while the dialog is open: 60 seconds, or 120 seconds with Output or Input OOB.
3. BLE Mesh Kit disconnects PB-GATT and automatically tries the same device's **Mesh Proxy** service.
   The connection becomes ready only after that proxy confirms the empty accept list and then the provisioner address with Filter Status replies.
   If that connection fails, use **Connect proxy** on the saved device to retry without another scan, or connect another proxy belonging to this same network.
4. **Set up models automatically** is checked by default in the provisioning dialog.
   Once the proxy is ready, enabled setup starts immediately: read Composition Data Page 0, add AppKey `0`, and bind every advertised application model on every element, including vendor models.
   Device-Key-only foundation models are skipped; Health and Opcodes Aggregator models remain eligible for AppKey binding.
   Provisioning, proxy connection and enabled setup share one busy operation, so another lamp cannot be provisioned between these stages.
   This avoids leaving lamps unconfigured while provisioning another device; some lamps discard their provisioning state if configuration is delayed.
   Uncheck the option to provision and connect the proxy without sending setup commands, then configure manually from **Nodes**.
5. Progress appears on **Discover** and in **Traffic**; successful completion is confirmed after setup.
   Failures are shown as incomplete setup and retain the local node record.
   Use **Nodes → Set up models** to retry while the lamp remains provisioned; reconnect a proxy first if needed.
   Individual **Composition data**, **Add AppKey 0**, and **Bind AppKey** commands remain available in the configuration client.
6. Use **SIG model controls** to send a command supported by that model, and inspect the received status in **Traffic**.
7. Use **Network** to observe the current/transmit IV, sequence counter, active transactions, and segmented-message receive `SeqAuth` floors before and after app restarts.

**Nodes → Command route** applies to setup, node configuration, physical reset, SIG and raw commands:
- **Automatic** prefers the destination node's ready direct proxy and otherwise uses the active ready proxy. Groups and unknown destinations use the active proxy.
- **Direct only** requires a ready connection to the stored destination node; group and unknown destinations fail before transmission.
- **Pinned proxy** transmits exclusively through the selected BLE ID, even when a direct connection is available. A disconnected pinned link stays selected and fails without fallback.

Routing selection is session-local and cannot change during an operation. Each multi-step operation captures its node and link.
Proxy filter handshakes always target the connecting link; beacon/filter controls on Network continue to use the active proxy.
Responses may arrive on any connected proxy because the shared replay cache may suppress duplicate deliveries.
Logs identify each proxy by name and BLE ID and record the native disconnect reason when available.
Automatic setup waits for a matching status before each dependent operation and reports confirmed bindings, skipped models, and rejected bindings separately.
Matching includes the node primary address, key indexes, and the element/model/company identifiers where applicable.
An AppKey Add failure stops binding; a rejected model binding is reported and the remaining models are attempted.
Transport failures stop setup and retain the local node record and previously confirmed operations; the lamp may independently discard its provisioning state.
Retrying setup sends the same local key and bindings again; it does not provision the node again.
Received Composition Data is saved through the library's existing `ProvisionedMeshNode` storage, including SIG and vendor models and feature flags.
BLE Mesh Kit restores the composition display on startup without a proxy connection.
Previously saved nodes may need one fresh Composition Data read to recover vendor models and feature flags omitted by older versions.
Known SIG models display their library-provided names alongside the IDs in both composition and configuration selection.
Vendor models are shown with their Company ID and Model ID.
When configuring manually, wait for successful configuration statuses between dependent operations.
Group control additionally requires a matching model subscription on each receiving node.
The app cannot join an unrelated existing network merely by connecting to its proxy; it needs that network's keys, and no network-import UI is provided.

### OOB authentication

The **Provisioning method** dialog lists only what the Provisioning Capabilities of the device report:

| Method | What the app asks for |
|--------|-----------------------|
| No OOB | Nothing; any device in range could take the place of the device. Missing when the device requires OOB authentication. |
| Static OOB | 1 to 32 bytes as hex, for example from a label on the device. |
| Output OOB | The output action and the number of digits or characters. During provisioning a second dialog asks for the value the device blinks, beeps, vibrates or shows. |
| Input OOB | The input action and the number of digits or characters. During provisioning a dialog shows the value to push, twist or enter at the device. |
| OOB public key | A switch, offered when the device publishes its public key outside the mesh, and the 64-byte key as hex, X then Y. |

**Traffic** logs the selected method without the static OOB value or the public key.
A wrong value fails the provisioning with a confirmation error and assigns no address.

An FBM test dongle in mesh mode (see [Hardware tests](#hardware-tests)) offers every method through its USB console.
`fbm oob static <hex>`, `fbm oob output <actions> <size>`, `fbm oob input <actions> <size>` and `fbm oob pubkey on` set what it reports, and each prints the settings line, with the public key to paste into the dialog when public key OOB is on.
During provisioning the console shows the output value as an `fbm-event oob-output` line, and `fbm oob enter <value>` enters the value the app shows.
On the nRF52840 Dongle, run `fbm reboot` and reopen the console before provisioning, because it stops sending these lines after it logged while no host read the console.
The commands are described in `docs/protocol/mesh.md` of the dongle repository.

### Broadcast

Select **Broadcast · 0xFFFF** alongside individual nodes to address All Nodes. SIG controls and the raw console start with this destination.
Broadcast uses unacknowledged SIG messages by default; the acknowledgement switch remains editable for experiments. Get, setup, configuration and node removal require an individual node.
Use Automatic or Pinned proxy routing; Direct only deliberately rejects group destinations. Receiving primary-element models must support the command and have AppKey `0` bound. See the [Bluetooth SIG address overview](https://www.bluetooth.com/blog/the-fundamental-concepts-of-bluetooth-mesh-networking-part-2/).

### Saved groups

**Saved groups** creates named ordinary groups through the library allocator and persists them in mesh storage.
The allocator uses `0xC000`–`0xFEFE`; the library reserves `0xFEFF` for application multi-selection.
Creating a group is local bookkeeping and does not configure any lamp.
Select an individual node and use **Add subscription** with the intended element/model, picking the saved group address.
Repeat for each receiving model, then select the group chip in **SIG model controls** to fill the destination and default to an unacknowledged command.
The acknowledgement switch and numeric address remain editable; Get requires a unicast destination.
Use Automatic or Pinned routing for group commands and query members individually to verify their received state.
**Forget group locally** requires confirmation and removes only the persisted group record.
Device subscriptions remain active; a later group may reuse that address and reach those devices.
Remove unwanted subscriptions before forgetting the local record.
Virtual groups and automatic membership tracking are not included.

### Model value controls

Binary OnOff and configuration states use switches.
Level, Lightness, CTL temperature/Delta UV, and HSL values offer integer sliders alongside exact decimal or `0x` hexadecimal input.
Network Transmit counts and interval steps also use sliders; Relay and Publication offer exact numeric inputs.
**Set SAR transmitter** exposes all seven production-builder fields as editable values from `0` to `15`, initially `5, 7, 2, 7, 1, 2, 0` in protocol field order.
These are encoded step/count values; editing does not transmit, and the resulting SAR Transmitter Status appears in node observations and Traffic.
Addresses, model IDs, scene numbers, encoded publication periods, and TTL values with a prohibited value remain numeric inputs.
Lightness, CTL and HSL start with Lightness `32768`; CTL and CTL Temperature start at `4000 K`.
HSL starts with zero saturation (white), OnOff starts on, and signed Generic Level starts at `0`.
All values remain editable; CTL sets brightness together with temperature, whereas CTL Temperature changes temperature and Delta UV only.
Changing a control edits the outgoing command; use the **Send** button named after the selected SIG command or **Send Config request** to transmit it.
SIG controls appear before node setup, configuration, diagnostics and saved group management to keep routine lamp control close to node selection.
Typing a group or broadcast destination defaults acknowledgement off, just like selecting a group chip; the switch remains available for deliberate experiments.
Group sends do not wait for a matched response, even when acknowledgement is requested.
Unsupported destinations are explained directly at the address field before sending.
These controls show requested values. A separate **Last received** value shows the latest retained matching status for the selected model and destination, with reception time and proxy.
**Read Node Identity** and **Set Node Identity** in the configuration client accept a subnet NetKey index (`0`–`4095`).
The Set switch selects stopped/running proxy advertising; returned status distinguishes stopped (`0`), running (`1`) and unsupported (`2`).
The command awaits a status for the requested subnet and reports nonzero configuration status as failure.
**Get current state** reads OnOff, Level, Lightness, CTL, CTL Temperature or HSL for a unicast element without sending Set values or allocating a TID. Scene Recall has no Get preset.
Get presets use `CustomAccessMessage` through the production encoder; opcode assignments were checked against [Wireshark's Bluetooth Mesh dissector](https://github.com/wireshark/wireshark/blob/master/epan/dissectors/packet-btmesh.c).

### Vendor model configuration

The configuration client supports **Vendor model** selection for AppKey Bind/Unbind, Publication Get/Set/Virtual Set and subscription Add/Delete/Replace/Clear/Read.
Enter the 16-bit Company ID and Model ID explicitly, or pick a vendor model from the selected element’s saved Composition Data.
These are standard Config messages using the node’s Device Key, not manufacturer-specific access commands.
The existing library builders encode all messages; the example app matches element, model, company and, where applicable, AppKey/subscription address using production status types.
Vendor subscription reads await the Vendor Model Subscription List response rather than the SIG list opcode.
Bind, Unbind and Publication Set accept an explicit AppKey index; automatic setup and Add AppKey continue to use index `0`.

### Model publication and retransmission controls

**Set publication** accepts a unicast or group destination; destination `0` disables the model’s publication.
**Use this device** fills the current provisioner address so reports can reach the device running the app through the configured proxy accept list.
For a group destination, add that address to the receiving proxy’s accept list in **Network → Proxy filter**.
**Set virtual publication** takes a 128-bit Label UUID in canonical UUID form or as 16 hex bytes and preserves its byte order.
This configures publication on the remote model; it does not install a local Label UUID/decryption context or create a managed virtual group.
Both Set variants offer SIG/vendor selection, AppKey index, Friendship Credential Flag, Publish TTL, encoded Publish Period, retransmit count and interval steps.
Publish TTL accepts `0`–`127` (including `1` for local elements only) or `255` to use the node’s Default TTL.
Period `0` disables periodic publication; the form shows the decoded duration for other values.
Publication retransmit intervals use 50 ms steps, while Relay and Network Transmit use 10 ms steps.
**Read publication** retrieves the current remote state; a successful Set reply confirms configuration, not that a report has already arrived.
**Set relay state** exposes state, retransmit count and interval separately.
**Read LPN poll timeout** queries the selected Friend for the entered LPN unicast address; replies for another LPN do not complete the request.
The returned PollTimeout value is in 100 ms units.

### Receive heartbeats on the device running the app

1. Connect a ready proxy and select the lamp that should send heartbeats.
2. In **Configuration client**, choose **Set heartbeat publication**.
3. Set the NetKey index (`0` after normal setup), choose **Use this device**, and keep Count Log `255`, Period Log `4` (every 8 seconds) and TTL `7` for a first experiment.
4. Press **Send Config request** and check the matching status; use **Read heartbeat publication** for readback.
5. Open **Traffic** and search for `Received heartbeat message` with RX entries visible.

Remote subscription counting, group reception and hardware reception on each platform still need separate hardware checks.

No model subscription or remote Heartbeat Subscription Set is needed for this local Traffic view.
The production transport parses heartbeats and writes source, destination, TTL, hops and features to its logger; the example app displays that existing log without implementing a second heartbeat parser.
For group reception, publish to a saved group and add its address to each receiving proxy’s accept list instead of using the provisioner address.
Destination `0` stops all publication; Count Log `0` or Period Log `0` stops periodic publication, while enabled feature-change triggers can still cause heartbeats.
Count Log accepts `0`–`17` or `255`; Period Log accepts `0`–`17`, and their decoded times/counts follow Mesh Protocol v1.1 §4.2.18.

**Set heartbeat subscription** configures the selected remote node’s heartbeat monitoring state.
Select the receiving node, enter the sending node’s unicast address as Source and the receiver’s primary address or a group as Destination, then choose a monitoring period and send.
**Read heartbeat subscription** reports the remote count log and minimum/maximum hops; it does not subscribe the device running the app.
Setting Source, Destination or Period Log to `0` stops monitoring.
Heartbeat configuration replies appear in received node statuses and command history; actual received heartbeat control messages appear in Traffic.
A local heartbeat statistics dashboard remains deferred until the library exposes typed heartbeat events.

### Received state and command history

**Received node state → Refresh** sequentially reads default TTL, beacon, relay, GATT Proxy, Friend and network transmit through one captured connection. It stops on transport failure; already received states remain visible with their individual timestamps.
The panel also lists received configuration and model statuses, including unsolicited reports and raw parameters, newest first. These are session observations, not a complete persisted configuration inventory or a guarantee that a device is still online.
Composition remains persisted separately.
Publication Get/Set, SIG/vendor Model AppKey Unbind and Model AppKey List are enabled.
Network Transmit and Relay Set use the corrected library encoders; received observations show decoded count and interval fields alongside raw parameters.
The count occupies bits 0–2 and the interval steps occupy bits 3–7; there are no alternate codecs in the example app.

**Command history** records commands that reached the send/await path: destination, outgoing proxy, expected status, wall-clock start time, elapsed duration and outcome. Timeouts, disconnects and nonzero Config status codes appear as failures. Raw, group and unacknowledged sends explicitly say that no status was awaited.
Status matching uses source/opcode and available configuration identifiers; an unsolicited matching status can satisfy a pending request, so this is not proof of causality.
Both histories retain at most the traffic store capacity per session and reset when creating a new local network. The node view filters them by the primary and element addresses. Completed command summaries also appear in **Traffic** under `COMMAND`; groups and proxy handshakes are available there.
No automatic polling or retries are added.

### Addresses for multiple nodes

The library allocates addresses; the app only suggests the library's next address and lets you enter a higher one.
Automatic allocation follows every known element, rather than only node primary addresses, and every address the library still excludes.
The library reserves the complete contiguous element range just before it sends the Provisioning Data, so an invalid range is rejected before network credentials are sent.
An attempt that fails earlier reserves nothing; one that fails afterwards keeps its range excluded, because the device may have received it.
Addresses below the highest used one are neither suggested nor accepted, and the addresses of a removed node stay excluded until the IV Index has increased by 2.
An exhausted unicast space is displayed explicitly.

Each additional unprovisioned lamp receives its own range.
A lamp already registered under the same Bluetooth ID cannot be provisioned again merely by selecting another address.
Use **Nodes → Remove node** to remove an individual saved node.
With **Reset the physical device first** enabled, BLE Mesh Kit sends Config Node Reset and removes the local record only after a matching Node Reset Status.
A timeout or disconnect retains the record and Device Key; the device may still have reset if its reply was lost.
Uncheck the option for offline local removal; the physical device stays provisioned and needs a physical reset before provisioning again.
Removal closes that device's proxy connection, deletes its saved Device Key, and clears its composition/status from the page.
Other nodes, shared network keys and the excluded addresses of removed nodes stay intact.
Resetting a lamp outside BLE Mesh Kit does not remove its local record, and resetting the local network does not reset physical lamps.
Local registration describes the saved node and keys; it does not prove that the lamp is currently connected or still uses those credentials.
Registered devices offer **Connect proxy** even if the last scan result still advertises PB-GATT.
Fresh GATT service discovery verifies the Proxy service and characteristics; the advertisement remains displayed as observed.

### Network identity and local keys

**Network** shows the public Network ID, managed-flooding NID and directed NID.
Use **Show keys** to inspect and copy this app's stored NetKey, AppKeys by index and Device Keys by node primary address.
The key view reads the production storage on demand and is hidden again when the local network changes.
Traffic and its exported logs continue to redact key material.

Traffic records the derived public identifiers when loading the mesh, starting provisioning and connecting a proxy.
Proxy connection diagnostics also record standard advertisement Service Data and compare an advertised public Network ID with the local mesh when available.
Compare these identifiers across an ordinary app restart without resetting the network to investigate persistence drift.
An advertisement comparison or seven-bit NID match does not authenticate a packet.
Node Identity/private advertisements do not expose a public Network ID for this comparison.

The current production Network Layer receives managed-flooding credentials only.
A different directed NID can therefore be a useful diagnostic candidate, but it does not establish why a peer failed to answer.

## Hardware tests

`integration_test/` provisions a real node: an FBM test dongle of the flutter_blue_max_test_dongle repository in mesh mode.
`oob_provisioning_test.dart` runs PB-GATT provisioning with No OOB, static OOB, every output and input OOB action and an OOB public key, and checks that a wrong static OOB value fails.
The test drives the dongle through its USB console (`integration_test/support/fbm_console.dart`): it sets the OOB methods with `fbm oob`, reads output values from the `fbm-event` lines and enters input values with `fbm oob enter`.
After every test the dongle is factory reset.

`tools/fbm.py list` of the dongle repository shows the console of each dongle.
Run the test on a Mac with the dongle plugged in:

```bash
integration_test/run_macos.sh integration_test/oob_provisioning_test.dart --dart-define=FBM_CONSOLE=/dev/cu.usbmodemXXXX
```

The script builds the test as the app and starts it with `open` instead of `flutter test -d macos`.
`flutter test` starts the app as a child of the calling process, so macOS checks the Bluetooth permission against that process, a terminal or an agent, and kills the app because that process has no Bluetooth usage description.
The first run of a new build asks once for the Bluetooth permission.
The debug entitlements include `com.apple.security.device.serial` for the console.

The dongle firmware needs the `fbm oob` command, which the nRF52840 Dongle and ESP32 firmware of the dongle repository have since `feature/mesh-oob`.

## Architecture

The app owns one `MeshNetworkManager` and its `MeshStorage` for the active network.
Provisioning and proxy connections use that owner, so IV state, outgoing sequence numbers, and received replay state remain coordinated.
The app imports the production mesh implementation through the two public libraries `package:ble_meshkit/ble_meshkit.dart` and `package:ble_meshkit_blue_max/ble_meshkit_blue_max.dart`, never through `src/` (the tests import a few `src/` files to build device-side fixtures).

| Layer | Responsibility |
|---|---|
| Example app UI and controller | Select targets, invoke mesh APIs, expose protocol state, record traffic, and manage local time controls |
| GATT bearer | Discover standard services and characteristics, connect, subscribe to notifications, and write proxy PDUs |
| Production mesh implementation | Provisioning, configuration and SIG messages, Proxy SAR, encryption, authentication, Network/Transport SAR, replay checks, IV Update, and SEQ persistence |
| `MeshStorage` | Persist the local network, nodes, keys, groups, and authoritative IV/SEQ security state |

The transport callbacks form the boundary between the mesh protocol stack and Bluetooth I/O.
The example app uses the existing production GATT provisioning adapter.
A wrapper of the example app (`ProvisioningGattDevice`) binds the attempt to one connection: it forwards provisioning bytes unchanged and ends the attempt when the link drops or the services change, because the device discards its provisioning session with the link.
The adapter discovers the services once per connection and only again after a reconnect, where it also re-enables notifications, so repeated provisioning steps retain the native characteristic identities used by the notification subscription.
Discovery failures can be retried while the connection remains valid.
Disconnects and service resets invalidate that provisioning attempt; retrying creates a fresh adapter and notification subscription.
The current example app implements GATT only.
After successful provisioning and PB-GATT cleanup, the same controller operation attempts a direct Proxy GATT connection to that device.
Proxy connection failures are reported separately from the completed provisioning and preserve the stored node, Device Key, and address allocation.
The transition does not run after a failed provisioning attempt or once the controller starts closing.

### GATT diagnostics

BLE Mesh Kit records standard Mesh Provisioning and Mesh Proxy service discovery snapshots, including characteristic instance IDs.
These identify changes in native GATT handles between discovery and notification setup without logging other devices' services.
A failed proxy connection is owned by the example app before setup starts, so cleanup still attempts the native disconnect if disabling notifications fails.
If native disconnect also fails, the link remains visible for another disconnect attempt and continues to block offline operations.
Discovery diagnostics do not retry notification setup or change protocol messages.
During PB-GATT, a read-only observer captures successful native writes to that device's Provisioning Data In characteristic.
It reassembles the outgoing Provisioning Data with the production SAR helper and authenticates/decrypts it with the active production session.
The audit compares its NetKey, IV Index, and assigned address with the values selected for the attempt, reporting public network identifiers and `MATCH` or `MISMATCH` without exposing keys.
This verifies what the application handed to the native Bluetooth writer; it does not prove which credentials the peer subsequently retains.
Traffic also records the stored Network ID before initialization and checks the local identity again immediately after provisioning.
On Darwin, repeated native discovery can assign new characteristic instance IDs while an existing Data Out subscription still filters for its original instance.
The adapter avoids this handle mismatch by discovering the services only once per connection, and the wrapper shares one discovery result during the attempt; the example app does not change the production provisioning sequence or replace Mesh protocol code.

## Feature matrix

“Implemented” describes the production code that is present, not a claim of complete Mesh specification coverage or successful hardware interoperability.
Configuration message builders can expose a remote feature without implementing that feature locally.
A recognized model name or opcode is not a complete client or server implementation.
This inventory covers the standard mesh stack and this example app.

**Status legend:** ✅ Available for the stated scope · 🟡 Partial or limited · ⛔ Blocked by a known defect · ❌ Not implemented or not exposed.
Library and example app statuses are independent; ✅ does not mean specification qualification or verified interoperability with every device.

| Feature | Library implemented | Example app UI exposed | Missing or limited |
|---|---|---|---|
| Standard discovery and PB-GATT provisioning | ✅ Standard service discovery and GATT provisioning | ✅ Scan, auto/manual primary address, validate and retain actual element ranges, persist Device Keys | The app offers every OOB method the device reports: Static, Output and Input OOB and an OOB public key; the library sets the IV Update flag in the Provisioning Data |
| Mesh Proxy GATT | ✅ Standard proxy PDUs, notifications, Proxy SAR, and transport | ✅ Connect after provisioning, retry saved devices without rescanning, connect multiple proxies, and select the active send link | GATT only in this app |
| Proxy filter | ✅ Accept/reject lists and address add/remove | ✅ Confirmed replacement and incremental edits; last reported type/count per connection | Replies must come from the edited proxy; Filter Status does not report address membership |
| Composition Data | ✅ Standard Config request and received composition data | ✅ Read elements, SIG Model IDs, and vendor Model IDs | Vendor binding and subscription controls use standard Config messages; vendor access payloads remain opaque |
| Remote NetKey/AppKey inventory | 🟡 List builders and decoders exist (odd-length index lists are parsed completely); NetKey List is not dispatched as a status | ❌ Deferred until NetKey List dispatch exists in the library | No example-app decoder or raw-byte workaround |
| AppKey and model binding | 🟡 Bind/unbind encoders corrected; model AppKey list decoders parse odd-length lists completely | 🟡 Automatic setup; individual SIG/vendor binding, unbinding and list reads with AppKey selection | Setup/Add AppKey use index `0` |
| Group subscriptions | ✅ Group and virtual-address configuration helpers | 🟡 Saved named groups; add, delete, overwrite, clear, and read SIG/vendor model subscriptions | Guided UI uses ordinary group addresses `0xC000`–`0xFEFF`; no virtual-label workflow |
| Model publication | ✅ Get/Set and virtual-address encoders, corrected retransmit status decoding | ✅ SIG/vendor Get/Set, virtual Label UUID Set, key/credential/period/TTL/retransmit controls | Virtual publication configures the peer; local virtual-address reception and virtual group management are not provided |
| Basic node configuration | ✅ Beacon, TTL, Relay, GATT Proxy, Friend, and Network Transmit Get/Set codecs | ✅ Guided reads and Set requests, editable Relay/Network Transmit counts and intervals, decoded observations | Values remain manual; remote hardware acceptance must be checked |
| Node Identity | ✅ Get/Set and status decoding | ✅ Read/start/stop with an editable NetKey index | Temporary proxy advertising, not lamp attention or renaming; replies are matched to the requested subnet |
| Heartbeat configuration | ✅ Publication/subscription Get/Set codecs with byte-order regression tests | ✅ Publication/subscription Get/Set with all fields; received heartbeats in Traffic | Subscription Set configures the selected remote node; no local heartbeat statistics API or dashboard |
| LPN PollTimeout | ✅ Get builder and typed status | ✅ Query a Friend for a specified LPN; match its address and retain the result | Queries existing friendships; does not implement a local Friend or LPN |
| Directed Forwarding | 🟡 Control Get/Set builders and status decoding | 🟡 Control Get preset | No guided Set, path management, or local forwarding implementation |
| SAR transmitter configuration | 🟡 Set builder and status decoding | ✅ Edit all seven transmitter fields | Mesh 1.1 support required on the node; no SAR Receiver editor or guided Transmitter Get |
| Generic OnOff, Generic Level, Light Lightness, Light CTL, CTL Temperature, Light HSL | ✅ Typed acknowledged/unacknowledged Set messages and status decoding | ✅ Get current state, send Set values, choose acknowledgement behavior, and inspect last received values | Required server models and AppKey bindings must exist on the target |
| Scenes | 🟡 Typed acknowledged/unacknowledged Scene Recall messages | 🟡 Recall a scene | No guided Scene Store/Delete or typed Scene Status workflow |
| Standard raw messages | ✅ Custom Config and Access message builders | ✅ Expert console for standard opcodes and parameter bytes | Vendor mode uses a separate Company ID/opcode builder; users supply literal parameters |
| IV Update, recovery, and Secure Network Beacons | ✅ Production state machine, authentication, timing gates, and persisted state | 🟡 Observe state, request an update, transmit a beacon, advance local time, inject an offline beacon | Local time acceleration does not accelerate peers; see the IV Update tools notes below |
| SEQ, replay protection, and Network/Transport SAR | ✅ Production allocation, persistence, replay checks, segmentation, reassembly, and ACK handling | 🟡 Inspect outgoing SEQ and segmented receive `SeqAuth` floors, stage SEQ forwards while offline, inspect protocol traffic | Unsegmented Network PDU replay floors remain enforced internally and are not displayed; no replay bypass or counter rewind |
| Node and local network reset | ✅ Standard Node Reset message and local storage reset | ✅ Remove one node locally, reset and remove after confirmation, or replace the local network | Local network reset does not reset physical nodes |
| Key Refresh | 🟡 NetKey/AppKey update and phase configuration message builders exist | 🟡 Remote phase query; no guided rotation flow | Complete multi-phase key replacement and key lifecycle management are not implemented |
| Health, Sensor, Time/Scheduler and other model families | 🟡 Some model identifiers/opcodes are known | ❌ No dedicated controls | Complete clients are not implemented; the listed lighting commands do not cover every state or operation of those model families |
| Network security and network ownership | ✅ Network/application encryption, MIC authentication, persisted IV/SEQ/replay state and a shared network context | ✅ Network identity, key inspection, state metrics and traffic | Not a complete crash-recovery or conformance certification |
| Custom bearers | ✅ Callback bearers (`ProvisioningManagerCustom`, `ProxyConnectionManagerCustom`) | ❌ No adapter for them | This app exercises GATT only |
| PB-ADV provisioning and native Advertising bearer | ❌ No complete implementation found in the standard stack | ❌ Not exposed | A GATT proxy supplies access to the radio mesh |
| Virtual addresses | 🟡 Label UUID, group/configuration and transport cryptography support | ❌ No guided Label UUID workflow | End-to-end hardware interoperability is not established by the presence of these helpers |
| Vendor access | 🟡 Generic vendor status reception | ✅ Raw vendor send and received messages in Traffic and node observations | Opaque payloads; no automatic vendor status matching |
| Local Relay, Friend and Low Power roles | ❌ No complete local role implementations | ❌ No local role controls | Configuring a remote node’s feature does not make this application a Relay, Friend or LPN |
| Remote Provisioning, Mesh Private Beacons and Mesh DFU/BLOB | ❌ No complete procedures found; some model IDs are recognized | ❌ No dedicated workflows | Requires protocol/client implementation beyond model-name recognition |
| Periodic Secure Network Beacon transmission | ❌ No periodic beacon scheduler | 🟡 Manual send; library sends on committed IV state changes | Sending a beacon does not establish that every peer accepted it |
| Network backup/import | 🟡 Local network, node, key and group persistence | ❌ No network backup/import UI | Traffic export is not a restorable mesh network backup |

The controls live in **Discover**, **Nodes**, **Network**, and **Traffic**.
Traffic distinguishes outgoing requests from received statuses and supports filtering, pausing the view, and copying the log.
**Copy visible log** exports exactly the filtered events currently displayed, including the frozen snapshot while the view is paused.
Search ignores surrounding whitespace and has a clear button; recording continues while only the view is paused.
Treat a transmitted request as pending until a matching successful status is received.

### Existing library limits

The configuration wire-format audit corrected little-endian numeric fields in Heartbeat Publication/Subscription Set, Model Publication Get/Set (including virtual publication), Model App Unbind/Get, LPN PollTimeout Get and composition metadata.
Publication, Relay and Network Transmit encode/decode count in bits 0–2 and interval steps in bits 3–7.
Fixed wire-vector tests exercise the production factories and status dispatch independently, including nonzero key indices, SIG/vendor identifiers and unchanged Label UUID octets.
The shared `HexUtils` defaults and `MeshUtils` key-index helpers remain unchanged.
Guided publication, SIG/vendor unbind, heartbeat Set, LPN PollTimeout Get and transmit presets use the validated codecs; their hardware interoperability still needs testing.
This was a targeted numeric wire-format audit, not a full protocol conformance review.
The raw Device Key configuration console still sends the literal parameter bytes entered by the user through `ConfigMessage.custom()`.

The remote key inventory is deferred: `ConfigAppKeyListStatusMessage`, `ConfigNetKeyListMessage`, `ConfigSigModelAppListMessage` and `ConfigVendorModelAppListMessage` parse lists with an odd number of indexes completely.
`ConfigNetKeyListMessage` does not extend `StatusMessage`, and `AccessMessageHandler` has no NetKey List dispatch case.
A guided inventory needs the NetKey List dispatch in the library first; the example app does not compensate with its own key-list parser.

The dashboard reads segmented receive replay floors through `MeshStorage.getLastReceivedSeqAuth()`.
Each value includes the received IV Index and `SeqAuth`, rather than only a 24-bit sequence number.
The getter also includes the production storage's pending in-memory replay overlay when persistence has not yet succeeded.
Unsegmented Network PDU replay protection has a separate internal floor with no public read accessor, so a missing segmented receive floor does not mean that unsegmented messages were unprotected or unobserved.

## IV Update tools

The local time controls operate on the production `IvUpdateManager`, `MeshStorage`, and authenticated beacon handling.
The controller uses `MeshNetworkManager.networkContext` for every GATT proxy and the offline simulation transport, so IV transitions, retained transmissions, sequence allocation, and ACK routing share one network lifetime.
Network reset disposes the old context and binds the app to the replacement; closing the app releases the current context after disconnecting its proxies.
They do not replace the protocol state machine with a test implementation.

### Test readiness

The local IV laboratory is available today; a guided, automatically evaluated multi-device hardware test is not.

| Scenario | Status | Current evidence or limitation |
|---|---|---|
| Observe current IV, transmit IV, phase and outgoing SEQ | ✅ Available | Network dashboard |
| Request an ordinary IV Update and exercise timing guards | ✅ Available | Production coordinator; no bypass of its transition rules |
| Accelerate local timing and restart the app | ✅ Available | Persisted local clock offset and IV/SEQ state |
| Send a Secure Network Beacon through a proxy | ✅ Available | Manual action and state-change sends; no periodic scheduler |
| Inject valid/invalid beacons, recovery indices and rejected jumps | ✅ Available offline | Real production authentication/receive path; no radio transmission |
| Cross the automatic SEQ initiation threshold | ✅ Available | Offline forward-only staging; subsequent real allocation crosses the threshold |
| Retain transmit IV during segmentation, ACK wait and retransmission | ✅ Library tests exist | No guided hardware stress scenario in the example app |
| Share sequence allocation and route ACKs across multiple proxies | ✅ Library tests exist | Hardware route selection is available; automated pass/fail evaluation is missing |
| Verify both lamps remain reachable before, during and after IV Update | 🟡 Manual | Use acknowledged unicast reads per lamp, reconnect and switch proxies |
| Accelerate the lamps’ IV timing | ❌ Not controlled by the app | Requires a locally enabled peer test mode or real elapsed time |
| Display peer beacon observations and per-device test outcomes | 🟡 Traffic inspection | No dedicated peer IV timeline or complete test report |

Existing tests exercise production code in [beacon tests](../packages/ble_meshkit/test/beacon/), [replay tests](../packages/ble_meshkit/test/transport/iv_update_replay_test.dart) and [cross-proxy ACK tests](../packages/ble_meshkit/test/transport/iv_update_ack_ownership_test.dart).
Their presence is not a hardware test result; do not duplicate their protocol implementations or coverage inside example app tests.

### First local experiment

On a fresh local network, with every proxy disconnected:

1. Request an IV Update immediately; the normal-operation timing guard retains IV Index `0`.
2. Advance local time by 96 hours, then request an IV Update; expect current IV Index `1`, IV Update in Progress, and transmit IV Index `0`.
3. Advance another 96 hours; maintenance can complete the update when no retained transmission blocks it, producing Normal Operation and transmit IV Index `1`.
4. Close and reopen the app; the IV phase and local time offset should persist.
5. Inject a beacon with **Invalid authentication** enabled; inspect the authentication rejection in **Traffic** and verify that IV state stays unchanged.

The explicit local network reset creates new keys and resets the local clock offset as well as IV/SEQ/replay state.
It leaves physical nodes on their old network, so use it deliberately when restarting an experiment.

### Time

Advancing local time applies a persisted offset to the app's protocol clock.
The operating system's clock and connected peers' clocks stay unchanged.
The offset survives app restarts so the local protocol clock does not move backwards when continuing an experiment.
An accelerated local transition therefore does not prove that a connected node has accepted the transition or met its own timing rules.
Use real elapsed time or explicitly coordinated peer test settings for interoperable timing tests.
The [Mesh Protocol specification, section 3.11.5.1](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/MshPRT_v1.1/out/en/index-en.html) defines a locally activated IV Update test mode that removes the 96-hour limit while preserving other protocol behavior.
The app's clock offset does not enable that mode on a lamp.
A successful local transition or completed beacon write does not prove that both lamps adopted the new IV state.
Inspect received beacon evidence and acknowledged unicast model responses separately; do not infer every node’s IV state solely from the connected proxy’s beacon.

### Authenticated beacon simulation

Local beacon simulation is available only while offline.
It creates an authenticated Secure Network Beacon with this network's key and feeds it through the production authentication and IV Update receive path.
It does not transmit the simulated beacon over Bluetooth or impersonate a remote node on air.
Use it to exercise ordinary update, completion, recovery, and rejection behavior without waiting for a peer to originate a beacon.

### Sequence staging

Offline sequence staging can only move the local provisioner's counter forwards.
It must never rewind a counter within the same transmit epoch.
A staged high counter can exercise the automatic IV Update initiation threshold and hard exhaustion behavior using subsequent real sends.
An ordinary update keeps the previous transmit IV and SEQ space until completion; completion commits the new transmit epoch and resets outgoing allocations through production code.

## Roadmap

This is the proposed implementation order, not a delivery schedule or a list of completed features.
The numbered milestones below are planned; the preceding API-enablement progress records smaller completed steps.
The [feature matrix](#feature-matrix) remains the inventory of what exists today.

**Scope legend:** 🧪 Example app work using existing library APIs · 📦 Library work requiring prior agreement · 🔌 Physical-device validation required.
Manual controls remain available alongside every guided workflow; changing an input alone must not send a command.
Protocol codecs and state machines stay in the production library.

| Order | Milestone | Scope | Dependency | Completion criterion |
|---|---|---|---|---|
| 1 | Observable lighting and command diagnostics | 🧪 🔌 | Existing model Get/Set and traffic APIs | A two-lamp run shows exactly what was requested, what each lamp reported and which operations timed out |
| 2 | Guided IV Update hardware test | 🧪 🔌 | Milestone 1; coordinated device timing for accelerated runs | An exported run separates local transitions, beacon observations and per-node reachability before/during/after the update |
| 3 | Repeatable device scenarios | 🧪 🔌 | Reuse the execution/reporting pieces from milestones 1–2 | The same bounded scenario can be rerun, cancelled and compared without hiding failures or sending extra commands after cancellation |
| 4 | Guided groups and subscriptions | 🧪 🔌 | Milestone 1; milestone 3 supplies repeatable checks | Two lamps respond to a configured group; after removing one subscription, only the remaining member follows the group command |
| 5 | Complete the configuration workflow | 📦 🧪 🔌 | Numeric codec fixes, key-list parsing and preset enablement complete; NetKey List dispatch and hardware validation remain | Publication, AppKey unbind/list and transmit settings work against supported peers |
| 6 | Network backup and additional model clients | 🧪 📦 🔌 | Storage/API audit; milestone 5 for publication-dependent tests | Each independently delivered feature passes its restore or device round-trip criteria below |
| 7 | Full Key Refresh workflow | 📦 🧪 🔌 | Agreed key-lifecycle design, reliable configuration and recoverable network state | Participating nodes use the new keys, interrupted rotation resumes safely and an excluded node cannot use the replacement keys |
| Later | Advanced Mesh features driven by target devices | 📦 🧪 🔌 | A concrete supported device and test objective for each feature | Each feature has its own protocol scope, interoperability evidence and example app controls |

### Immediate API-enablement progress

| Item | Status | Next step |
|---|---|---|
| Full SAR Transmitter editor | ✅ Implemented in the example app | Verify against a Mesh 1.1 device supporting SAR Configuration; UI checks are not hardware evidence |
| Node Identity Get/Set | ✅ Implemented in the example app | Verify temporary advertising on hardware; subnet matching and rejection handling are tested |
| Remote key inventory | ⛔ Deferred | Add NetKey List dispatch in the mesh library first |
| Heartbeat Set workflow | ✅ Implemented in the example app | Editable publication/subscription fields, remote readback and local Traffic reception; summary dashboard remains planned |
| Directed Forwarding control | 🟡 Get preset enabled | Support the Set ignore value for unsupported Directed Friend state in the library |
| Named groups | ✅ Implemented in the example app | Local create/forget and saved-address selection; multi-node membership orchestration remains planned |
| Manual vendor model configuration | ✅ Implemented in the example app | AppKey bind/unbind, publication and ordinary subscriptions with Company ID matching; verify on target hardware |

### Library extraction and platform strategy

The long-term goal is a standalone Dart implementation with progressively broader Bluetooth Mesh protocol coverage, exercised through this example app.
This app is the example of the `ble_meshkit` package.
Features requiring protocol fixes stay deferred; no alternate codecs or protocol workarounds are added to the example app.
The library tasks below are a backlog for the extracted package, not authorization to modify the current library.

- [ ] Establish an independent mesh package boundary and move existing protocol tests with the implementation.
- [ ] Audit dependencies on Flutter/platform services, storage, logging and clocks; define the necessary boundaries before moving code.
- [ ] Keep protocol state and encoding separate from platform-specific BLE bearer adapters.
- [ ] Preserve IV/SEQ/replay persistence and network ownership semantics through extraction, with an explicit migration strategy wherever storage changes.
- [ ] Retarget the example app to the standalone package and use it for regression and device interoperability checks.
- [ ] Track platform support by capability: discovery, PB-GATT, Proxy GATT, notifications, reconnect, persistence and any additional bearer.
- [ ] Record build, automated-test and physical-device evidence separately for Android, iOS, macOS, Windows, Linux and Web where a viable bearer exists.

Cross-platform coverage is a goal, not a current support claim.
A shared Dart implementation does not by itself establish Bluetooth API availability, permission behavior or bearer support on every platform.
Unsupported capabilities should be explicit in the app rather than silently emulated.

### 1. Observable lighting and command diagnostics

- [ ] Add a combined OnOff, Lightness and CTL state read for supported models, with per-value timestamps and source element addresses.
- [ ] Include outgoing model values, destination, route and acknowledgement mode in command summaries; keep key material redacted.
- [ ] Show requested values next to received values without treating a matching status as proof that the requested value was applied.
- [ ] Distinguish send completion, received status, timeout and configuration rejection in exported results.
- [ ] Check both lamps individually, including the “On but dark” case and a disconnected destination.

This small milestone provides the measurements needed by the IV test before introducing a general scenario editor.

### 2. Guided IV Update hardware test

- [ ] Capture the local IV phase, transmit IV, SEQ, selected proxies and timestamped model-read baseline for each selected node.
- [ ] Provide explicit checkpoints for initiation, in-progress traffic, completion and post-update verification using the existing production coordinator.
- [ ] Record authenticated beacon observations separately from local state and device model replies; do not assign a proxy beacon's state to every node.
- [ ] Add checkpoints for app restart, reconnect and switching between proxies, retaining the run report across the app restart.
- [ ] Export a chronological report with passed, failed, skipped and unverified steps, plus relevant traffic.
- [ ] Keep offline simulation and physical-device runs visibly separate; record the local clock offset and the operator's peer test-mode setup.

**Acceptance:** complete a local simulated cycle and a separate two-lamp hardware cycle with acknowledged reads before, during and after the transition.
A hardware cycle must remain pending or explicitly incomplete when peer timing cannot be exercised; local time acceleration alone cannot pass it.
Detailed peer diagnostics that require new library APIs belong in a separately agreed library change.

### 3. Repeatable device scenarios

- [ ] Extract reusable sequencing/reporting from the IV workflow without duplicating the mesh state machine.
- [ ] Add editable Read → Set → verify → wait steps with explicit node/element targets, routes and expected status values.
- [ ] Add bounded repetitions, configurable delays, cancellation and an explicit stop/continue policy on failure.
- [ ] Save scenario definitions and export results with response times, timeouts and per-node outcomes.
- [ ] Keep retries opt-in and report every attempt; never silently retry destructive operations.

**Acceptance:** rerun the same two-node scenario, deliberately disconnect a route and verify that failure handling and cancellation stop subsequent scheduled sends as configured.
Messages already handed to the bearer cannot be recalled and must remain visible in the report.
These are device experiments, not replacements for existing library unit tests.

### 4. Guided groups and subscriptions

- [ ] Select a group address and eligible models on multiple elements using stored composition data.
- [ ] Add subscriptions sequentially, match configuration statuses and read back the resulting subscription lists.
- [ ] Send an unacknowledged group command, then query each member individually to verify its state.
- [ ] Support removing members and report partial configuration without claiming the whole group is ready.
- [ ] Reuse scenario execution for repeated group tests while retaining raw/manual subscription controls.

**Acceptance:** verify both membership and non-membership behavior on two lamps.
Ordinary group addresses come first; virtual Label UUID groups require a separate end-to-end library review before guided support.

### 5. Complete the configuration workflow

- [x] Fix library byte order for publication Get/Set, Model App Unbind and SIG/vendor Model App Get.
- [x] Correct Publication/Relay/Network Transmit count and interval encoding/decoding in the library.
- [x] Extend library tests against production code with independent wire vectors for the corrected formats.
- [x] Enable corrected SIG/vendor publication and unbind, heartbeat Set, LPN PollTimeout Get and transmit presets after codec validation.
- [x] Correct model AppKey list parsing and enable the list preset.
- [x] Add guided publication configuration and readback with reports available in Traffic and received statuses.
- [ ] Verify publication reception on target hardware, including virtual destination handling in the library.
- [x] Expose AppKey selection for bind/unbind/publication and NetKey selection for heartbeat publication; automatic setup still uses AppKey `0`.

**Acceptance:** write and read back configuration on a supported lamp, observe its publication and verify expected behavior after AppKey unbinding/rebinding.
No alternate encoders should be introduced in the example app to bypass a library defect.

### 6. Network backup and additional model clients

Deliver these independently, choosing model clients according to the test devices' composition data.
Audit the existing library APIs first; missing codecs or restore capabilities require prior agreement on library changes.

| Feature | Planned scope | Acceptance |
|---|---|---|
| Network backup/import | Versioned backup of nodes, keys, composition, allocation and authoritative IV/SEQ/replay state; explicit handling of sensitive key material | Restore a controlled, inactive network and communicate without reusing outgoing nonces; reject stale or incompatible state rather than blindly replacing a live network |
| Scenes | Store, recall, delete and read scene registers/status through production messages | A lamp stores two distinct lighting states, recalls each and confirms deletion |
| Health | Supported fault and attention operations with decoded results | A supported lamp returns a Health response; attention and fault behavior are reported separately |
| Heartbeat | Publication/subscription configuration and an observation summary | Two supported nodes produce the expected heartbeat evidence; lack of evidence stays distinguishable from a successful configuration write |
| Vendor console | ✅ Delivered: explicit company/opcode selection and payload input through the production vendor message path | Raw TX and opaque RX are available; device-specific workflows still need compatible hardware validation |
| Virtual groups | Label UUID management and guided subscriptions/publication after library review | Two devices communicate with the intended virtual group using the correct label context |

Backup restoration is a security-state operation, not merely JSON import.
Its design must address stale backups, active copies of the same provisioner and monotonic IV/SEQ history before restore is enabled.

### 7. Full Key Refresh workflow

- [ ] Design persistent old/new NetKey and AppKey ownership, phase transitions and restart recovery in the library.
- [ ] Implement and verify receive/transmit key selection, beacon flags and removal of obsolete keys in production code.
- [ ] Add an example app workflow with participating/excluded nodes, per-node phase progress and explicit phase advancement.
- [ ] Exercise interrupted distribution, offline nodes, app restart and an excluded node on hardware.

**Acceptance:** complete rotation without losing participating nodes; demonstrate recovery from an interrupted phase and rejection of traffic secured only with retired keys after revocation.
Existing Key Update and Phase message factories alone are insufficient for this milestone.

### Later: advanced Mesh features

Remote Provisioning, Mesh Private Beacons, complete Directed Forwarding management and Mesh DFU/BLOB each need their own library design and compatible test devices.
Sensor and Time/Scheduler clients should be added when they serve an actual device-testing need.
For this application's provisioner/client role, implementing its own Relay, Friend or Low Power role has lower priority than reliable configuration and model clients.

### Delivery and verification

Implement each milestone in small, independently reviewable changes and update the feature matrix when its behavior becomes available.
Test example app orchestration and user flows where they add coverage; extend existing library tests for protocol changes instead of duplicating them in the example app.
Record hardware results separately from automated test results, including device firmware, route and test conditions.
Changes to the production mesh library require agreement before implementation; this roadmap does not authorize them.

## Boundaries

- Health model controls are not implemented.
- A full Key Refresh workflow is not implemented.
- This example does not claim Bluetooth Mesh conformance or hardware validation; successful local checks do not establish peer interoperability.

### Additional configuration blockers

The Directed Control Get factory uses `0x807B`, as assigned by [Bluetooth SIG Assigned Numbers](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/Assigned_Numbers/out/en/index-en.html).
Heartbeat Publication/Subscription Set byte order is corrected in the library.
The Configuration client exposes both Get and Set operations; see the heartbeat reception workflow above.
Directed Control Set also rejects `0xFF` for Directed Friend, which is needed to leave that state unchanged, including unsupported implementations.

### Remote Key Refresh phase diagnostics

**Read Key Refresh phase** queries the selected node for a chosen subnet NetKey index.
The reply must match that index; a nonzero configuration status is reported as a failure.
The returned phase is visible in received observations and Traffic.
This read-only operation neither distributes new keys nor advances a phase; complete Key Refresh remains deferred.

### Raw vendor access

Choose **Vendor / AppKey** in the raw console, enter Company ID (`0`–`65535`), vendor opcode (`0`–`63`), destination and hex payload.
The app uses `CustomAccessMessage.vendor` and the normal AppKey `0` transport path.
Payloads may contain up to 377 bytes; virtual destinations require label context and remain unavailable here.
Sending does not decode vendor semantics or claim a matching response; inspect Traffic and individual node observations.

### Proxy filter diagnostics

The Network page shows the active proxy and its last received filter type, entry count and timestamp.
**Replace proxy filter** clears the filter, selects accept/reject mode and adds the entered addresses.
Accept-list replacement adds the provisioner address first so node responses can return.
**Add addresses** and **Remove addresses** modify the existing filter without changing its type or clearing other entries.
Each request waits for a valid Filter Status on the same connection; switching the active proxy does not redirect a running edit.
The app sends one address per request and displays the reported count, which can stay unchanged for duplicates, absent removals or a full filter.
There is no address-list readback or invented Filter Get operation, so a received status does not prove membership.
Incremental edits allow all nonzero 16-bit addresses, including virtual addresses as filter entries; this does not enable sending virtual access messages without label context.
Removing the provisioner from an accept list or adding it to a reject list can hide node responses.
Replacement is sequential and may be only partially applied if the connection fails; the displayed status remains the last one actually received.
