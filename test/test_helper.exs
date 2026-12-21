# Modules prepared for Mimic mocking (used by the streaming unit tests to
# avoid opening live connections). The connection tests mock the thin
# ExWebull.Transport adapter instead of the giant generated
# Tortoise311.Connection / GRPC.Stub / EventService.Stub modules, so
# Mimic only ever copies one small module — the one-shot BEAM patch cost
# of the giants used to dominate the suite (see issue #16).
Mimic.copy(ExWebull.Transport)
Mimic.copy(ExWebull.FIX.Transport)

ExUnit.start()
