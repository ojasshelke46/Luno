"""Loads the pyannote WeSpeaker checkpoint in weights-only mode, with inert stand-ins
for pyannote's metadata types (no pyannote code is imported or executed)."""
import sys, types, enum, torch

def load(path):
    task = types.ModuleType("pyannote.audio.core.task")
    class Problem:  # stand-ins: hold whatever the pickle hands them
        def __init__(self, *args): self.args = args
    class Resolution:
        def __init__(self, *args): self.args = args
    class Specifications:
        def __setstate__(self, state): self.__dict__.update(state if isinstance(state, dict) else {})
    for cls in (Problem, Resolution, Specifications):
        cls.__module__ = "pyannote.audio.core.task"
        setattr(task, cls.__name__, cls)
    for name in ("pyannote", "pyannote.audio", "pyannote.audio.core"):
        sys.modules.setdefault(name, types.ModuleType(name))
    sys.modules["pyannote.audio.core.task"] = task
    from torch.torch_version import TorchVersion
    torch.serialization.add_safe_globals([Problem, Resolution, Specifications, TorchVersion])
    return torch.load(path, map_location="cpu", weights_only=True)
