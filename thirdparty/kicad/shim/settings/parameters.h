// The router's settings are set by the workbench, so nothing is read from or written to a file.
#pragma once
#include <functional>
#include <string>
#include <wx/wx.h>

struct PARAM_BASE
{
    virtual ~PARAM_BASE() {}
};
template <typename T> struct PARAM : PARAM_BASE
{
    template <typename... A> PARAM( const std::string&, A... ) {}
};
template <typename T> struct PARAM_ENUM : PARAM_BASE
{
    template <typename... A> PARAM_ENUM( const std::string&, A... ) {}
};
template <typename T> struct PARAM_LAMBDA : PARAM_BASE
{
    PARAM_LAMBDA( const std::string&, std::function<T()>, std::function<void( T )>, T ) {}
};
