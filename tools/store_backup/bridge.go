//go:build !storebridge_test

package main

/*
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
int DGStoreKeychainRead(const char *key, void **data, size_t *size);
int DGStoreKeychainWrite(const char *key, const void *data, size_t size);
int DGStoreKeychainRemove(const char *key);
*/
import "C"

import (
	"bytes"
	"encoding/json"
	"io"
	"unsafe"

	"github.com/rs/zerolog"
)

type nativeBacking struct{}

func (nativeBacking) Read() ([]byte, error) {
	key := C.CString("vault-v1")
	defer C.free(unsafe.Pointer(key))
	var data unsafe.Pointer
	var size C.size_t
	status := C.DGStoreKeychainRead(key, &data, &size)
	if data != nil {
		defer C.free(data)
	}
	if status == -25300 {
		return nil, errMissing
	}
	if status != 0 || data == nil || size == 0 || uint64(size) > maxVaultBytes {
		return nil, errStorage
	}
	return C.GoBytes(data, C.int(size)), nil
}

func (nativeBacking) Write(data []byte) error {
	if len(data) == 0 || len(data) > maxVaultBytes {
		return errStorage
	}
	key := C.CString("vault-v1")
	defer C.free(unsafe.Pointer(key))
	if C.DGStoreKeychainWrite(key, unsafe.Pointer(&data[0]), C.size_t(len(data))) != 0 {
		return errStorage
	}
	return nil
}

var bridgeService = newService(nativeBacking{}, normalClient)

func init() { zerolog.SetGlobalLevel(zerolog.Disabled) }

//export DGStoreRequest
func DGStoreRequest(input *C.char) *C.char {
	response := failed("invalid_request")
	if input != nil {
		size := C.strnlen(input, 65537)
		if size > 0 && size <= 65536 {
			data := C.GoBytes(unsafe.Pointer(input), C.int(size))
			var r request
			decoder := json.NewDecoder(bytes.NewReader(data))
			decoder.DisallowUnknownFields()
			if decoder.Decode(&r) == nil {
				var extra any
				if decoder.Decode(&extra) == io.EOF {
					response = bridgeService.handle(r)
				}
			}
			clear(data)
			r.Password, r.AuthCode = "", ""
		}
	}
	data, _ := json.Marshal(response)
	return C.CString(string(data))
}

//export DGStoreCancel
func DGStoreCancel(operationID *C.char) {
	if operationID == nil || C.strnlen(operationID, 37) != 36 {
		return
	}
	bridgeService.cancel(C.GoString(operationID))
}

//export DGStoreFree
func DGStoreFree(value *C.char) { C.free(unsafe.Pointer(value)) }

func main() {}
