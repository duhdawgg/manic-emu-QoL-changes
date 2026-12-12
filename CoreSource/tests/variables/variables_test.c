/* GET_VARIABLE's copies (runloop.c manic_variable_copy, extracted by run.sh): each key keeps
 * one copy, freed when the key is asked for again; run under LeakSanitizer/ASan. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "copy_block.inc"
static int failures;
#define CHECK(c, m) do { if (!(c)) { failures++; printf("FAIL: %s\n", m); } } while (0)
int main(void)
{
   char layout[64];
   const char *a, *b;
   int i;
   strcpy(layout, "0,0,256,192,256,0,256,192,512,384");
   a = manic_variable_copy(&manic_variable_copies[0], layout);
   CHECK(a && !strcmp(a, layout) && a != layout, "first copy");
   b = manic_variable_copy(&manic_variable_copies[2], "citra layout");
   CHECK(!strcmp(a, layout), "another key freed this key's copy");
   CHECK(b && !strcmp(b, "citra layout"), "second key");
   strcpy(layout, "changed");
   CHECK(!strcmp(a, "0,0,256,192,256,0,256,192,512,384"), "copy follows the source");
   for (i = 0; i < 100000; i++) /* a long session of settings changes */
      a = manic_variable_copy(&manic_variable_copies[0], layout);
   CHECK(!strcmp(a, "changed"), "latest copy");
   for (i = 0; i < 6; i++) /* RetroArch keeps the last copies for the app's lifetime */
      free(manic_variable_copies[i]);
   if (failures) return 1;
   printf("variables_test: all checks passed (100000 requests, no leaks)\n");
   return 0;
}
