package main

import (
  "github.com/11notes/go-eleven"
)

const (
	APP_ROOT string = "/joplin"
	OPT_ROOT string = "/opt/joplin/server"
)

func main(){
	// variables to files
	eleven.Container.EnvToFile("SAML_IDP_CONFIG_FILE", APP_ROOT + "/etc/idp.xml")
	eleven.Container.EnvToFile("SAML_SP_CONFIG_FILE", APP_ROOT + "/etc/sp.xml")

	// start app
	eleven.Container.RunFrom(OPT_ROOT, "/usr/local/bin", "node", []string{"./dist/app.js"}, []string{})
}