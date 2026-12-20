#define JPEG_INTERNALS
#include "jinclude.h"
#include "jpeglib.h"
#include "jsimd.h"
#include "jdct.h"
#include "jsimddct.h"

#ifdef WITH_SIMD

EXTERN(void) jsimd_ycc_rgb_convert(j_decompress_ptr cinfo, JSAMPIMAGE input_buf, JDIMENSION input_row, JSAMPARRAY output_buf, int num_rows);

GLOBAL(unsigned int)
jsimd_set_ycc_rgb(j_decompress_ptr cinfo)
{
  return BITS_IN_JSAMPLE == 8 && (RGB_PIXELSIZE == 3 || RGB_PIXELSIZE == 4);
}

GLOBAL(unsigned int)
jsimd_set_ycc_rgb565(j_decompress_ptr cinfo)
{
  return 0;
}

GLOBAL(void)
jsimd_color_deconvert(j_decompress_ptr cinfo, JSAMPIMAGE input_buf, JDIMENSION input_row, JSAMPARRAY output_buf, int num_rows)
{
  jsimd_ycc_rgb_convert(cinfo, input_buf, input_row, output_buf, num_rows);
}

GLOBAL(unsigned int)
jsimd_set_h2v1_upsample(j_decompress_ptr cinfo)
{
  return 0;
}

GLOBAL(void)
jsimd_h2v1_upsample(j_decompress_ptr cinfo, jpeg_component_info *compptr, JSAMPARRAY input_data, JSAMPARRAY *output_data_ptr)
{
}

GLOBAL(unsigned int)
jsimd_set_h2v2_upsample(j_decompress_ptr cinfo)
{
  return 0;
}

GLOBAL(void)
jsimd_h2v2_upsample(j_decompress_ptr cinfo, jpeg_component_info *compptr, JSAMPARRAY input_data, JSAMPARRAY *output_data_ptr)
{
}

GLOBAL(unsigned int)
jsimd_set_h2v1_fancy_upsample(j_decompress_ptr cinfo)
{
  return BITS_IN_JSAMPLE == 8;
}

GLOBAL(unsigned int)
jsimd_set_h2v2_fancy_upsample(j_decompress_ptr cinfo)
{
  return BITS_IN_JSAMPLE == 8;
}

GLOBAL(unsigned int)
jsimd_set_h2v1_merged_upsample(j_decompress_ptr cinfo)
{
  return 0;
}

GLOBAL(void)
jsimd_h2v1_merged_upsample(j_decompress_ptr cinfo, JSAMPIMAGE input_buf, JDIMENSION in_row_group_ctr, JSAMPARRAY output_buf)
{
}

GLOBAL(unsigned int)
jsimd_set_h2v2_merged_upsample(j_decompress_ptr cinfo)
{
  return 0;
}

GLOBAL(void)
jsimd_h2v2_merged_upsample(j_decompress_ptr cinfo, JSAMPIMAGE input_buf, JDIMENSION in_row_group_ctr, JSAMPARRAY output_buf)
{
}

GLOBAL(unsigned int)
jsimd_set_idct_islow(j_decompress_ptr cinfo)
{
  return DCTSIZE == 8 && BITS_IN_JSAMPLE == 8 && sizeof(JCOEF) == 2 && sizeof(ISLOW_MULT_TYPE) == 2;
}

GLOBAL(unsigned int)
jsimd_set_idct_ifast(j_decompress_ptr cinfo)
{
  return 0;
}

GLOBAL(void)
jsimd_idct_ifast(j_decompress_ptr cinfo, jpeg_component_info *compptr, JCOEFPTR coef_block, JSAMPARRAY output_buf, JDIMENSION output_col)
{
}

GLOBAL(unsigned int)
jsimd_set_idct_float(j_decompress_ptr cinfo)
{
  return 0;
}

GLOBAL(void)
jsimd_idct_float(j_decompress_ptr cinfo, jpeg_component_info *compptr, JCOEFPTR coef_block, JSAMPARRAY output_buf, JDIMENSION output_col)
{
}

GLOBAL(unsigned int)
jsimd_set_idct_2x2(j_decompress_ptr cinfo)
{
  return 0;
}

GLOBAL(void)
jsimd_idct_2x2(j_decompress_ptr cinfo, jpeg_component_info *compptr, JCOEFPTR coef_block, JSAMPARRAY output_buf, JDIMENSION output_col)
{
}

GLOBAL(unsigned int)
jsimd_set_idct_4x4(j_decompress_ptr cinfo)
{
  return 0;
}

GLOBAL(void)
jsimd_idct_4x4(j_decompress_ptr cinfo, jpeg_component_info *compptr, JCOEFPTR coef_block, JSAMPARRAY output_buf, JDIMENSION output_col)
{
}
#endif
