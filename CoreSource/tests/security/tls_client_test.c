/* Connects to 127.0.0.1:<port> with RetroArch's own TLS code (net_socket_ssl_mbed.c), expecting the
 * certificate of <host>. Exit 0: connected and got data, 1: refused. */
#include <arpa/inet.h>
#include <netdb.h>
#include <netinet/in.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

void *ssl_socket_init(int fd, const char *domain);
int ssl_socket_connect(void *state, void *data, bool timeout_enable, bool nonblock);
int ssl_socket_send_all_blocking(void *state, const void *data, size_t len, bool no_signal);
int ssl_socket_receive_all_blocking(void *state, void *data, size_t len);
void ssl_socket_close(void *state);
void ssl_socket_free(void *state);

/* the parts of net_socket.c it needs */
int socket_connect(int fd, void *data)
{
   struct addrinfo *a = (struct addrinfo*)data;
   return connect(fd, a->ai_addr, a->ai_addrlen);
}
bool socket_connect_with_timeout(int fd, void *data, int ms) { return !socket_connect(fd, data); }
bool socket_set_block(int fd, bool block) { return true; }
int socket_close(int fd) { return close(fd); }
bool isagain(int val) { return false; }

int main(int argc, char **argv)
{
   char buf[8] = {0};
   struct sockaddr_in sa = {0};
   struct addrinfo ai    = {0};
   int fd                = socket(AF_INET, SOCK_STREAM, 0);
   void *state;
   sa.sin_family         = AF_INET;
   sa.sin_port           = htons(atoi(argv[1]));
   sa.sin_addr.s_addr    = htonl(INADDR_LOOPBACK);
   ai.ai_addr            = (struct sockaddr*)&sa;
   ai.ai_addrlen         = sizeof(sa);
   if (!(state = ssl_socket_init(fd, argv[2])))
      return 2;
   if (ssl_socket_connect(state, &ai, false, false) < 0)
      return 1;
   ssl_socket_send_all_blocking(state, "token", 5, true);
   ssl_socket_receive_all_blocking(state, buf, 2);
   ssl_socket_close(state);
   ssl_socket_free(state);
   return strncmp(buf, "ok", 2) ? 3 : 0;
}
