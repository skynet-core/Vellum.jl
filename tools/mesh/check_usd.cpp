// Compare the OpenUSD simpleMaterial fixture through ASCII, crate and packaged layers.
#include <tbb/version.h>
#include <pxr/usd/ar/asset.h>
#include <pxr/usd/ar/packageUtils.h>
#include <pxr/usd/ar/resolver.h>
#include <pxr/usd/usd/stage.h>
#include <pxr/usd/usdGeom/mesh.h>
#include <pxr/usd/usdGeom/metrics.h>
#include <pxr/usd/usdShade/materialBindingAPI.h>
#include <pxr/usd/usdUtils/usdzPackage.h>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <tuple>

namespace fs = std::filesystem;
using namespace pxr;

static void require(bool ok, const char *message) {
    if (!ok) throw std::runtime_error(message);
}

struct Card {
    double meters;
    TfToken axis, interpolation;
    SdfPath material;
    VtVec3fArray points;
    VtIntArray counts, indices;
    VtVec2fArray uv;
    std::string texture;

    auto values() const {
        return std::tie(meters, axis, interpolation, material, points, counts, indices, uv, texture);
    }
};

static Card read_card(const UsdStageRefPtr &stage, bool packaged) {
    require(bool(stage), "could not open stage");
    auto mesh = UsdGeomMesh::Get(stage, SdfPath("/simpleMaterial/card"));
    require(bool(mesh), "card mesh missing");
    VtVec3fArray points;
    VtIntArray counts, indices;
    VtVec2fArray uv;
    auto st = mesh.GetPrim().GetAttribute(TfToken("primvars:st"));
    TfToken interpolation;
    require(mesh.GetPointsAttr().Get(&points) && mesh.GetFaceVertexCountsAttr().Get(&counts) &&
            mesh.GetFaceVertexIndicesAttr().Get(&indices) && st.Get(&uv) &&
            st.GetMetadata(TfToken("interpolation"), &interpolation), "mesh attributes missing");
    require(points.size() == 4 && indices.size() == 4 && counts.size() == 1 &&
            counts[0] == 4 && uv.size() == 4, "expected one textured quad");
    auto material = UsdShadeMaterialBindingAPI(mesh.GetPrim()).ComputeBoundMaterial();
    require(material.GetPath() == SdfPath("/simpleMaterial/boardMat"), "unexpected material binding");
    auto color = stage->GetAttributeAtPath(SdfPath("/simpleMaterial/boardMat/PBRShader.inputs:diffuseColor"));
    SdfPathVector connections;
    require(color && color.GetConnections(&connections) && connections == SdfPathVector{
                SdfPath("/simpleMaterial/boardMat/diffuseTexture.outputs:rgb")}, "lost texture connection");
    auto shader = stage->GetPrimAtPath(material.GetPath().AppendChild(TfToken("diffuseTexture")));
    SdfAssetPath path;
    require(shader && shader.GetAttribute(TfToken("inputs:file")).Get(&path), "no texture binding");
    require(!packaged || ArIsPackageRelativePath(path.GetResolvedPath()), "texture resolved outside the archive");
    auto image = ArGetResolver().OpenAsset(ArResolvedPath(path.GetResolvedPath()));
    require(image && image->GetSize() == 104567, "packaged texture did not resolve");
    auto buffer = image->GetBuffer();
    require(bool(buffer), "could not read texture bytes");
    return {UsdGeomGetStageMetersPerUnit(stage), UsdGeomGetStageUpAxis(stage), interpolation,
            material.GetPath(), points, counts, indices, uv, std::string(buffer.get(), image->GetSize())};
}

int main(int argc, char **argv) {
    try {
        if (argc != 3) throw std::runtime_error("usage: check_usd INPUT.usdz NEW_OUTPUT_DIR");
        auto stage = UsdStage::Open(argv[1]);
        const Card original = read_card(stage, true);
        const fs::path output = fs::absolute(argv[2]);
        require(fs::create_directory(output), "output directory must be new");
        fs::create_directory(output / "0");
        std::ofstream file(output / "0/USDLogoLrg.png", std::ios::binary);
        file.write(original.texture.data(), original.texture.size());
        file.close();
        require(bool(file), "could not write texture");
        // Author the edit in an anonymous copy of the original archive's root layer.
        auto layer = SdfLayer::CreateAnonymous("card.usda");
        layer->TransferContent(stage->GetRootLayer());
        auto edit = UsdStage::Open(layer);
        require(edit && edit->GetDefaultPrim().SetDisplayName("Vellum card"), "could not author edit");
        for (const char *name : {"card.usda", "card.usdc"})
            require(layer->Export((output / name).string()), "could not export layer");
        require(UsdUtilsCreateNewUsdzPackage(SdfAssetPath((output / "card.usdc").string()),
                                             (output / "card.usdz").string()), "could not package stage");
        for (const char *name : {"card.usda", "card.usdc", "card.usdz"}) {
            auto reopened = UsdStage::Open((output / name).string());
            const Card actual = read_card(reopened, fs::path(name).extension() == ".usdz");
            require(actual.values() == original.values(),
                    "geometry, units, UVs, material binding or texture changed");
            require(reopened->GetDefaultPrim().GetDisplayName() == "Vellum card", "lost authored edit");
            std::cout << name << " matched geometry, UVs, edit and " << actual.texture.size()
                      << " texture bytes\n";
        }
    } catch (const std::exception &err) {
        std::cerr << err.what() << '\n';
        return 1;
    }
    return 0;
}
