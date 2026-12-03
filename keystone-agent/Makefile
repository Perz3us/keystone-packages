include $(TOPDIR)/rules.mk

PKG_NAME:=keystone-agent
PKG_VERSION:=1.0.1
PKG_RELEASE:=1
PKG_LICENSE:=GPL-3.0-or-later
PKG_MAINTAINER:=perz3us

include $(INCLUDE_DIR)/package.mk

define Package/keystone-agent
  SECTION:=utils
  CATEGORY:=Utilities
  TITLE:=One-call screen data for the Keystone app
  DEPENDS:=+rpcd
  PKGARCH:=all
endef

define Build/Compile
endef

define Package/keystone-agent/install
	$(INSTALL_DIR) $(1)/usr/libexec/rpcd \
		$(1)/usr/share/rpcd/acl.d $(1)/usr/share/keystone-agent
	$(INSTALL_BIN) ./files/keystone-agent.rpcd $(1)/usr/libexec/rpcd/keystone.agent
	$(INSTALL_DATA) ./files/keystone-agent.acl.json $(1)/usr/share/rpcd/acl.d/keystone-agent.json
	$(INSTALL_DATA) ./files/lib/*.sh $(1)/usr/share/keystone-agent/
	echo $(PKG_VERSION) > $(1)/usr/share/keystone-agent/version
endef

define Package/keystone-agent/postinst
#!/bin/sh
[ -n "$$IPKG_INSTROOT" ] || {
	/etc/init.d/rpcd reload
}
exit 0
endef

define Package/keystone-agent/prerm
#!/bin/sh
exit 0
endef

define Package/keystone-agent/postrm
#!/bin/sh
[ -n "$$IPKG_INSTROOT" ] || {
	/etc/init.d/rpcd reload
}
exit 0
endef

$(eval $(call BuildPackage,keystone-agent))