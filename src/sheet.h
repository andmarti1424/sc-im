#include "sc.h"

int find_missing_sheet(struct roman * doc, const char * command, const char ** name);
int refers_to_missing_sheet(const char * command);
struct sheet * search_sheet(struct roman * doc, char * name);
struct sheet * new_sheet(struct roman * doc, char * name);
int get_num_sheets(struct roman * doc);
void free_session(struct session * session);
void delsheet(struct roman * roman, char * name, int force);
void delete_sheet(struct roman * roman, struct sheet * sh, int flg_free);
void delete_doc(struct session * session, struct roman * doc);
