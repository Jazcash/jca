// JCA (jazcash.com/jca): plain 2D levelshot shaders that override map paks' own shaders of the same
// name. A UI <img src="/levelshots/<map>.jpg"> is looked up as shader "levelshots/<map>" first, so a
// map pak that defines one hides our picture. The client keeps the last definition of a name, loading
// scripts in filename order, so this file's name has to sort after the map's.
// Same passes as the engine's default 2D shader (r_shader.c, SHADER_TYPE_2D).

// 50u1ca1.pk3's scripts/50u1ca1.shader animmaps its three own levelshots
levelshots/50u1ca1
{
	nopicmip
	nomipmaps
	{
		map levelshots/50u1ca1.jpg
		blendFunc blend
		rgbGen vertex
		alphaGen vertex
	}
}
