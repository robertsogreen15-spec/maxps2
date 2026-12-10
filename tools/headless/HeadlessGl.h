// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "maxps2/LibretroHost.h"

#include <memory>
#include <string>

class HeadlessGl : public maxps2::GlContext {
public:
	virtual std::string Renderer() = 0;
};

std::unique_ptr<HeadlessGl> CreateHeadlessGl(int w, int h);
