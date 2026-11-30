"""WeSpeaker ResNet34 (pyannote/wespeaker-voxceleb-resnet34-LM, CC BY 4.0) → CoreML.
The network is written out here from the published architecture; weights load strictly.
Input: 80-bin Kaldi fbank after mean normalisation, [1, T, 80]. Output: a 256-d embedding."""
import sys, numpy as np, torch, torch.nn as nn, torch.nn.functional as F, torchaudio
import coremltools as ct
from load_weights import load

class BasicBlock(nn.Module):
    def __init__(self, inp, out, stride):
        super().__init__()
        self.conv1 = nn.Conv2d(inp, out, 3, stride, 1, bias=False); self.bn1 = nn.BatchNorm2d(out)
        self.conv2 = nn.Conv2d(out, out, 3, 1, 1, bias=False); self.bn2 = nn.BatchNorm2d(out)
        self.shortcut = nn.Sequential()
        if stride != 1 or inp != out:
            self.shortcut = nn.Sequential(nn.Conv2d(inp, out, 1, stride, bias=False), nn.BatchNorm2d(out))
    def forward(self, x):
        y = F.relu(self.bn1(self.conv1(x)))
        y = self.bn2(self.conv2(y))
        return F.relu(y + self.shortcut(x))

class ResNet34(nn.Module):
    def __init__(self, m=32, feat_dim=80, embed_dim=256):
        super().__init__()
        self.conv1 = nn.Conv2d(1, m, 3, 1, 1, bias=False); self.bn1 = nn.BatchNorm2d(m)
        def layer(inp, out, n, stride):
            blocks = [BasicBlock(inp, out, stride)] + [BasicBlock(out, out, 1) for _ in range(n - 1)]
            return nn.Sequential(*blocks)
        self.layer1 = layer(m, m, 3, 1); self.layer2 = layer(m, m * 2, 4, 2)
        self.layer3 = layer(m * 2, m * 4, 6, 2); self.layer4 = layer(m * 4, m * 8, 3, 2)
        self.seg_1 = nn.Linear(m * 8 * (feat_dim // 8) * 2, embed_dim)
    def forward(self, fbank):                      # [B, T, F]
        x = fbank.permute(0, 2, 1).unsqueeze(1)    # [B, 1, F, T]
        x = F.relu(self.bn1(self.conv1(x)))
        x = self.layer4(self.layer3(self.layer2(self.layer1(x))))
        x = x.reshape(x.shape[0], -1, x.shape[-1]) # [B, C*F', T]
        mean = x.mean(dim=-1)
        # Unbiased variance written out (CoreML has no var op); the frame count stays dynamic.
        frames = torch.ones_like(x).sum(dim=-1)
        variance = ((x - mean.unsqueeze(-1)) ** 2).sum(dim=-1) / (frames - 1)
        std = torch.sqrt(variance + 1e-7)
        return self.seg_1(torch.cat([mean, std], dim=-1))

class Wrapper(nn.Module):
    def __init__(self): super().__init__(); self.resnet = ResNet34()
    def forward(self, fbank): return self.resnet(fbank)

def fbank(wave16k):
    feats = torchaudio.compliance.kaldi.fbank(torch.as_tensor(wave16k, dtype=torch.float32)[None] * 32768, num_mel_bins=80, frame_length=25,
                                              frame_shift=10, dither=0.0, sample_frequency=16000, window_type="hamming", use_energy=False)
    return feats - feats.mean(dim=0, keepdim=True)

if __name__ == "__main__":
    checkpoint, out = sys.argv[1], sys.argv[2]
    model = Wrapper()
    sd = {k: v for k, v in load(checkpoint)["state_dict"].items()}
    missing, unexpected = model.load_state_dict(sd, strict=True), None
    model.eval()
    example = torch.randn(1, 200, 80)
    traced = torch.jit.trace(model, example)
    mlmodel = ct.convert(traced, inputs=[ct.TensorType(name="fbank", shape=(1, ct.RangeDim(lower_bound=50, upper_bound=3000, default=200), 80))],
                         outputs=[ct.TensorType(name="embedding")], minimum_deployment_target=ct.target.macOS14,
                         compute_precision=ct.precision.FLOAT16, convert_to="mlprogram")
    mlmodel.short_description = "WeSpeaker ResNet34 speaker embedding (pyannote/wespeaker-voxceleb-resnet34-LM, CC BY 4.0). Input: mean-normalised 80-bin Kaldi fbank."
    mlmodel.license = "CC BY 4.0 (WeSpeaker authors; pyannote.audio wrapper by Hervé Bredin; trained on VoxCeleb)"
    mlmodel.save(out)
    # Check the conversion against PyTorch on a few lengths.
    for frames in (80, 160, 400, 1200):
        x = torch.randn(1, frames, 80)
        reference = model(x).detach().numpy()[0]
        got = mlmodel.predict({"fbank": x.numpy()})["embedding"].reshape(-1)
        cos = float(np.dot(reference, got) / np.linalg.norm(reference) / np.linalg.norm(got))
        print(f"frames {frames}: cosine(torch, coreml) = {cos:.5f}")
