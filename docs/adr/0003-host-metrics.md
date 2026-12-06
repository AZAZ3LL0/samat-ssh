# Host metrics in core v4

The REST snapshot and WebSocket event use the same HostMetrics schema.
The five additional properties are optional for decoding stored v3 snapshots.
A v4 sampler emits each property, using null when a source is unavailable.
An empty list means enumeration succeeded. Zero swap capacity means swap is disabled.

Disk rows describe mounted local filesystems. Capacity belongs to the filesystem,
while throughput belongs to its backing block device and may repeat across mounts.
Network rows describe individual interfaces. Rates are byte counter deltas divided
by elapsed seconds, and are unknown on the first observation or after a counter reset.
