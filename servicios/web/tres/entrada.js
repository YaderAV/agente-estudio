// =============================================================
// Lo que el aula 3D usa de three.js (licencia MIT), en un solo archivo.
//
// El panel no se compila: se sirve tal cual. Esta es la unica pieza que
// se arma aparte, una vez, porque el navegador no puede importar
// "three" por su nombre con la politica de seguridad del panel. Solo hay
// que repetirlo para cambiar de version o para usar algo mas de three:
//
//   cd servicios/web/tres
//   npm install --no-save --ignore-scripts three@0.188.0 esbuild
//   npx esbuild entrada.js --bundle --format=esm --minify --legal-comments=inline --outfile=../static/js/lib/tres.js
// =============================================================

export {
  ACESFilmicToneMapping, AdditiveBlending, AmbientLight, BackSide, Box3, BoxGeometry, BufferAttribute, BufferGeometry, CanvasTexture,
  CapsuleGeometry, CatmullRomCurve3, CircleGeometry, Color, ConeGeometry, CylinderGeometry, DirectionalLight, DodecahedronGeometry,
  DoubleSide, Euler, ExtrudeGeometry, Float32BufferAttribute, Fog, Group, HalfFloatType, HemisphereLight, IcosahedronGeometry,
  InstancedMesh, LatheGeometry, Matrix4, Mesh, MeshBasicMaterial, MeshLambertMaterial, MeshStandardMaterial, NeutralToneMapping,
  Object3D, OctahedronGeometry, PCFShadowMap, PerspectiveCamera, PlaneGeometry, PointLight, Points, PointsMaterial, Quaternion,
  Raycaster, RingGeometry, Scene, ShaderMaterial, Shape, ShapeGeometry, SphereGeometry, SpotLight, SRGBColorSpace, TorusGeometry,
  TubeGeometry, UniformsLib, UniformsUtils, Vector2, Vector3, WebGLRenderTarget, WebGLRenderer,
} from "three";
export { RoundedBoxGeometry } from "three/addons/geometries/RoundedBoxGeometry.js";
export { mergeGeometries, mergeVertices } from "three/addons/utils/BufferGeometryUtils.js";
export { EffectComposer } from "three/addons/postprocessing/EffectComposer.js";
export { RenderPass } from "three/addons/postprocessing/RenderPass.js";
export { UnrealBloomPass } from "three/addons/postprocessing/UnrealBloomPass.js";
export { OutputPass } from "three/addons/postprocessing/OutputPass.js";
export { GLTFLoader } from "three/addons/loaders/GLTFLoader.js";
