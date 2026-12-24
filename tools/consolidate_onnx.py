import onnx, os, glob

D = r"D:\Naqaa_Android\assets\models"
for path in glob.glob(os.path.join(D, "*.onnx")):
    m = onnx.load(path, load_external_data=True)
    onnx.save_model(m, path, save_as_external_data=False)
    print(path, os.path.getsize(path))
for f in glob.glob(os.path.join(D, "*.npz")) + glob.glob(os.path.join(D, "*.data")):
    os.remove(f)
    print("removed", f)
